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


def verify(directory):
    password = secrets.token_hex(24)
    db_port = port()
    env = {key: os.environ[key] for key in
           ("PATH", "HOME", "LANG", "TMPDIR", "NODE_PATH", "GOPATH", "PUB_CACHE",
            "FLUTTER_ROOT", "MIX_HOME", "HEX_HOME") if key in os.environ}
    env.update(MIX_ENV="test", POSTGRES_USER="postgres", POSTGRES_PASSWORD=password,
               POSTGRES_HOST="127.0.0.1", POSTGRES_PORT=db_port, POSTGRES_DB="review_v3",
               RELAY_TEST_PORT=port(), CONSENSUS_CHROME="1")

    def run(*args, cwd=RELAY, **extra):
        result = subprocess.run(args, cwd=cwd, env={**env, **extra}, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        output = result.stdout.replace(password, "[temporary]")
        if result.returncode or "--- SKIP" in output:
            print(output[-3000:])
            raise RuntimeError(f"{args[0]} failed or skipped required coverage")
        for line in output.splitlines():
            if " tests, " in line or line.startswith(("Result:", "ok\t", "ok ", "== Running")):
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
        run("mix", "ecto.migrate", "--to", "20261215000002")
        down = run("mix", "ecto.rollback", "--step", "3")
        up = run("mix", "ecto.migrate")
        for version in range(20261215000000, 20261215000003):
            if str(version) not in down or str(version) not in up:
                raise RuntimeError(f"missing rollback/reapply evidence for {version}")
        print("Three pilot migrations rolled back and reapplied", flush=True)
        suites = sorted(str(p.relative_to(RELAY)) for p in (RELAY / "test").glob("v3_*test.exs"))
        suites.extend(f"test/{name}_test.exs" for name in (
            "consensus", "community_session", "community_badge", "client_integrity", "recaptcha_verifier"))
        run("node", "--test", "tools/consensus_p1/service.test.mjs", cwd=ROOT)
        result = run("mix", "test", *suites)
        if " excluded" in result or " skipped" in result or "Result: 0 passed" in result:
            raise RuntimeError("incomplete Relay suite")
        url = f"postgres://postgres:{password}@127.0.0.1:{db_port}/cv_synthetic_test?sslmode=disable"
        result = run("go", "test", "-race", "./internal/trustedchain", "-count=1", "-v",
                     cwd=ISSUER, CV_INTEROP="1", CV_BROWSER="1", CV_RELAY="1", CV_TEST_DB=url)
        print(result.count("\n--- PASS:"), "witness tests passed")
        run("go", "test", "-race", "./internal/api", "./internal/nullifier", "-count=1", cwd=ISSUER)
        run("node", "tools/elix_p2/handoff_browser.mjs", cwd=ROOT)
        print("Chrome draft handoff passed with synthetic endpoints")
    finally:
        run(*ctl, "-m", "fast", "stop")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="elix-", dir="/tmp") as temp:
        verify(Path(temp))

