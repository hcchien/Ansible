"""Run V3 and witness checks only against a disposable loopback cluster."""
import os
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
RELAY = ROOT / "ansible_relay/phoenix"
ISSUER = ROOT / "ansible_issuer/go"


def port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return str(sock.getsockname()[1])


def verify(directory, *, feed_load=False):
    password = secrets.token_hex(24)
    db_port = port()
    env = {key: os.environ[key] for key in
           ("PATH", "HOME", "LANG", "TMPDIR", "NODE_PATH", "GOPATH", "PUB_CACHE",
            "FLUTTER_ROOT", "MIX_HOME", "HEX_HOME") if key in os.environ}
    env.update(MIX_ENV="test", POSTGRES_USER="postgres", POSTGRES_PASSWORD=password,
               POSTGRES_HOST="127.0.0.1", POSTGRES_PORT=db_port, POSTGRES_DB="review_v3",
               RELAY_TEST_PORT=port(), CONSENSUS_CHROME="1", PILOT_LOAD="1",
               CONSENSUS_LOAD=os.environ.get("CONSENSUS_LOAD", "0"))

    def run(*args, cwd=RELAY, **extra):
        result = subprocess.run(args, cwd=cwd, env={**env, **extra}, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        output = result.stdout.replace(password, "[temporary]")
        if result.returncode or "--- SKIP" in output:
            if args[:2] == ("mix", "test"):
                # Show the failing case even if SQL debug output follows it.
                for line in output.splitlines():
                    if line.lstrip().startswith(("1) test ", "test/")):
                        print(line[:240])
            print(output[-3000:])
            raise RuntimeError(f"{args[0]} failed or skipped required coverage")
        for line in output.splitlines():
            if line.startswith("FEED ") or " tests, " in line or line.startswith(("P67 ", "P2 recompute_ms=", "Result:", "ok\t", "ok ", "== Running")):
                print(line, flush=True)
        return output

    pw = directory / "password"
    pw.write_text(password)
    pg = str(directory / "db")
    run("initdb", "-U", "postgres", "-D", pg, "--auth-host=scram-sha-256",
        "--auth-local=trust", "--pwfile", str(pw), "--encoding=UTF8", "--locale=C")
    ctl = ("pg_ctl", "-D", pg, "-w")
    run(*ctl, "-l", str(directory / "pg.log"), "-o",
        f"-k {directory} -h 127.0.0.1 -p {db_port}", "start")
    try:
        for name in ("review_v3", "cv_synthetic_test"):
            run("createdb", "-U", "postgres", "-h", str(directory), "-p", db_port, name)
        if os.environ.get("P12_HTTP") == "1":
            run("mix", "ecto.migrate")
            run("mix", "test", "test/v3_safety_reports_test.exs", "test/safety_report_controller_test.exs",
                "test/account_notifications_test.exs", "test/forum_host_moderation_test.exs", P12_HTTP="1")
            return
        if feed_load:
            run("mix", "ecto.migrate")
            run("mix", "run", "--no-start", "bench/feed.exs", FEED_LOAD="isolated",
                FEED_SCENARIO=os.environ.get("FEED_SCENARIO", "native"))
            return
        run("mix", "ecto.migrate", "--to", "20261215000002")
        # Exercise the cutover with a real pending row in this disposable database.
        def sql(statement):
            return run("psql", "-XAt", "-v", "ON_ERROR_STOP=1", "-U", "postgres",
                       "-h", str(directory), "-p", db_port, "-d", "review_v3", "-c", statement).strip()

        sql("""
            WITH owner AS (
              INSERT INTO hosted_accounts (id, did, handle, auth_method, auth_subject_hash,
                public_key_hex, genesis_commitment, inserted_at, updated_at)
              VALUES (gen_random_uuid(), 'did:example:draft', 'draft_fixture', 'email',
                'synthetic', repeat('0',64), '{}', now(), now()) RETURNING id, did
            )
            INSERT INTO staged_drafts (handoff_id, account_id, did, board_id, entity_type,
              payload, required_tier, status, expires_at, inserted_at, updated_at)
            SELECT 'dh_fixture', id, did, 'example', 'thread', '{"content":"unpublished"}',
              2, 'pending_verification', now()+interval '15 minutes', now(), now() FROM owner
        """)
        run("mix", "ecto.migrate", "--to", "20261216000000")
        if sql("SELECT to_regclass('public.staged_drafts') IS NULL") != "t":
            raise RuntimeError("draft table still present")
        if sql("SELECT count(*) FROM hosted_contents WHERE author_did='did:example:draft'") != "0":
            raise RuntimeError("pending draft was published")
        down = run("mix", "ecto.rollback", "--step", "4")
        if sql("SELECT count(*) FROM staged_drafts") != "0":
            raise RuntimeError("rollback restored unpublished content")
        sql("DELETE FROM hosted_accounts WHERE did='did:example:draft'")
        up = run("mix", "ecto.migrate", "--to", "20261216000002")
        reverted = run("mix", "ecto.rollback", "--step", "1")
        if "20261216000002" not in reverted or sql("SELECT to_regclass('public.companion_events') IS NULL") != "t":
            raise RuntimeError("activity migration rollback failed")
        run("mix", "ecto.migrate", "--to", "20261217000000")
        witness_column = ("SELECT count(*) FROM information_schema.columns "
                          "WHERE table_schema='public' AND table_name='consensus_responses' "
                          "AND column_name='witnessed' AND is_nullable='NO'")
        if sql(witness_column) != "1":
            raise RuntimeError("missing witness vote column")
        run("mix", "ecto.rollback", "--step", "1")
        if sql(witness_column) != "0":
            raise RuntimeError("witness vote rollback failed")
        run("mix", "ecto.migrate")
        for version in (*range(20261215000000, 20261215000003), 20261216000000):
            if str(version) not in down or str(version) not in up:
                raise RuntimeError(f"missing rollback/reapply evidence for {version}")
        print("Pilot and draft removal migrations rolled back and reapplied", flush=True)
        suites = sorted(str(p.relative_to(RELAY)) for p in (RELAY / "test").glob("v3_*test.exs"))
        suites.extend(f"test/{name}_test.exs" for name in (
            "legacy_claim", "legacy_account_data_migration", "board_subscriptions", "hosted_public_actors",
            "feed_engagement", "legacy_content_migration", "explore_lookup", "metrics",
            "consensus", "consensus_witness", "community_session", "community_badge", "client_integrity", "recaptcha_verifier"))
        run("node", "--test", "tools/consensus_p1/service.test.mjs", cwd=ROOT)
        result = run("mix", "test", *suites)
        if any(f"P67 {name} n=150 " not in result for name in ("food", "film", "activity")):
            raise RuntimeError("missing pilot load evidence")
        if env["CONSENSUS_LOAD"] == "1" and "P2 recompute_ms=" not in result:
            raise RuntimeError("missing consensus load evidence")
        if " excluded" in result or " skipped" in result or "Result: 0 passed" in result:
            raise RuntimeError("incomplete Relay suite")
        url = f"postgres://postgres:{password}@127.0.0.1:{db_port}/cv_synthetic_test?sslmode=disable"
        result = run("go", "test", "-race", "./internal/trustedchain", "-count=1", "-v",
                     cwd=ISSUER, CV_INTEROP="1", CV_BROWSER="1", CV_RELAY="1", CV_TEST_DB=url)
        print(result.count("\n--- PASS:"), "witness tests passed")
        run("go", "test", "-race", "./internal/api", "./internal/nullifier", "-count=1", cwd=ISSUER)
        run("node", "tools/elix_p2/local_draft_browser.mjs", cwd=ROOT)
        print("Chrome local-only draft passed with synthetic endpoints")
    finally:
        run(*ctl, "-m", "fast", "stop")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="elix-", dir="/tmp") as temp:
        verify(Path(temp), feed_load=os.environ.get("FEED_LOAD") == "1")

