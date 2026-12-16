#!/usr/bin/env python3
"""Deploy an existing Elix V3 service; retain identity keys and unrelated settings."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import time
import urllib.request

MANIFEST = Path(__file__).with_name('v3-services.json')


def target(project, environment, component, service='__AUTO__'):
    manifest = json.loads(MANIFEST.read_text())
    if project != manifest['project']:
        raise ValueError('Project does not match the reviewed deployment manifest')
    env = manifest['environments'][environment]
    selected = env[component]
    if service not in ('__AUTO__', selected['service']):
        raise ValueError('Service does not match the selected environment/component')
    return manifest, env, selected


def source_label_args(image, commit):
    labels = 'managed-by=elix-v3,architecture=v3,gcb-build-id=' + image.rsplit(':', 1)[1]
    if commit:
        if len(commit) != 40 or any(c not in '0123456789abcdef' for c in commit):
            raise ValueError('Source commit must be a full Git SHA')
        return ['--labels=' + labels + ',commit-sha=' + commit]
    return ['--labels=' + labels, '--remove-labels=commit-sha']


def revision_tag(image):
    # Cloud Run limits service name + tag to 46 characters.
    return 'v-' + hashlib.sha256(image.encode()).hexdigest()[:12]


def probe(url, expected=None):
    with urllib.request.urlopen(url, timeout=15) as response:
        if not expected:
            return {"http_status": response.status}
        data = json.load(response)
    if expected and any(data.get(k) != v for k, v in expected.items()):
        raise ValueError('Unexpected health response')
    return data


def wait_for(url, expected, seconds=180):
    deadline = time.monotonic() + seconds
    while True:
        try:
            return probe(url, expected)
        except Exception:
            if time.monotonic() >= deadline:
                raise RuntimeError('Health check timed out: ' + url) from None
            time.sleep(5)


def deploy(args):
    manifest, env, selected = target(args.project, args.environment, args.component, args.service)
    prefix = f"{manifest['region']}-docker.pkg.dev/{args.project}/{manifest['repository']}/"
    if not args.image.startswith(prefix) or ':' not in args.image[len(prefix):]:
        raise ValueError('Image must have an immutable build tag in the project registry')
    if args.image.rsplit(':', 1)[1] == 'latest':
        raise ValueError('Mutable latest tag is not a deployment identifier')
    region = manifest['region']

    def cloud(*parts, output=False):
        cmd = ['gcloud', *parts, '--project='+args.project, '--region='+region, '--quiet']
        if output:
            return json.loads(subprocess.check_output(cmd + ['--format=json'], text=True))
        subprocess.run(cmd, check=True)

    name = selected['service']
    cloud('run', 'services', 'describe', name, output=True)  # Update only provisioned services.
    common = ['--image='+args.image, '--service-account='+selected['service_account'],
              *source_label_args(args.image, args.commit)]
    secrets = ('VERIFICATION_SERVICE_TOKEN='+env['verification_secret']+':latest,'
               'VERIFICATION_EVENTS_TOKEN='+env['events_secret']+':latest')

    def rollout(extra, health_path=None, expected=None):
        tag = revision_tag(args.image)
        cloud('run', 'services', 'update', name, *common, *extra, '--no-traffic', '--tag='+tag)
        state = cloud('run', 'services', 'describe', name, output=True)
        revision = state['status']['latestReadyRevisionName']
        if revision != state['status']['latestCreatedRevisionName']:
            raise RuntimeError('Candidate revision is not ready')
        if health_path:
            tagged = next(t for t in state['status']['traffic'] if t.get('tag') == tag)
            if (args.environment == 'dev' and args.component == 'issuer' and
                    tagged.get('revisionName') != revision):
                raise RuntimeError('Candidate tag does not identify the ready revision')
            candidate = tagged['url']
            wait_for(candidate+health_path, expected)
            if args.component == 'core':
                wait_for(candidate+'/readyz', {'status': 'ready'})
            if args.component == 'issuer' and args.environment == 'dev':
                # Test the candidate, not the old revision on the public origin.
                wait_for(candidate+'/health', {'status': 'ok'})
                wait_for(candidate+'/ready', {'status': 'ready', 'tw_provider': 'configured'})
        cloud('run', 'services', 'update-traffic', name, '--to-revisions='+revision+'=100')
        cloud('run', 'services', 'update-traffic', name, '--remove-tags='+tag)

    if args.component == 'core':
        job = selected['migration_job']
        executions = cloud('run', 'jobs', 'executions', 'list', '--job='+job, output=True)
        if any(not e.get('status', {}).get('completionTime') for e in executions):
            raise RuntimeError('A migration execution is already running')
        settings = ['--min-instances=1', '--max-instances=1', '--max=1', '--memory=1Gi',
                    '--add-cloudsql-instances='+manifest['cloud_sql_instance'],
                    '--update-secrets='+secrets,
                    '--update-env-vars=ACTIVITY_PUB_DELIVERY_ENABLED=false,CLIENT_INTEGRITY_ENABLED=true,'
                    'VERIFICATION_SERVICE_URL='+env['issuer']['public_origin']]
        # The first cutover freezes old HTTP writers before the adoption migration.
        # Repeat deployments also fail safely in maintenance if migration fails.
        maintenance_settings = [x + ',ELIX_MAINTENANCE_MODE=true' if x.startswith('--update-env-vars=') else x for x in settings]
        cloud('run', 'services', 'update', name, *common, *maintenance_settings, '--no-traffic', '--tag=v3-maint')
        state = cloud('run', 'services', 'describe', name, output=True)
        revision = state['status']['latestReadyRevisionName']
        if revision != state['status']['latestCreatedRevisionName']:
            raise RuntimeError('Maintenance revision failed to start')
        cloud('run', 'services', 'update-traffic', name, '--to-revisions='+revision+'=100')
        wait_for(selected['url']+'/health', {'status': 'maintenance'})
        cloud('run', 'services', 'update-traffic', name, '--remove-tags=v3-maint')
        cloud('run', 'jobs', 'update', job, '--image='+args.image,
              '--service-account='+selected['service_account'], '--memory=1Gi',
              '--set-cloudsql-instances='+manifest['cloud_sql_instance'],
              '--update-secrets=DATABASE_URL='+selected['database_secret']+':latest',
              '--update-env-vars=ELIX_MAINTENANCE_MODE=false',
              '--command=/app/bin/ansible_relay', '--args=eval,AnsibleRelay.Release.migrate()',
              '--tasks=1', '--parallelism=1', '--max-retries=0', '--task-timeout=900s')
        cloud('run', 'jobs', 'execute', job, '--wait')
        normal_settings = [x + ',ELIX_MAINTENANCE_MODE=false' if x.startswith('--update-env-vars=') else x for x in settings]
        rollout(normal_settings,
                '/health', {'status': 'ok', 'content_storage': 'direct'})
        wait_for(selected['url']+'/readyz', {'status': 'ready'})
    elif args.component == 'frontend':
        wait_for(env['core']['url']+'/health', {'status': 'ok', 'content_storage': 'direct'}, 2400)
        rollout(['--update-env-vars=RELAY_BASE_URL='+env['core']['url']+
                 ',APPVIEW_URL='+env['core']['url']+',PUBLIC_RELAY_ORIGIN='+env['core']['public_origin']], '/')
    elif args.component == 'issuer':
        rollout(['--min-instances=1', '--max-instances=1', '--max=1',
                 '--add-cloudsql-instances='+manifest['cloud_sql_instance'],
                 '--update-secrets='+secrets,
                 '--update-env-vars=MOCK_MODE=false,ELIX_CORE_API_URL='+env['core']['url']+
                 ',PASSPORT_VERIFIER_URL='+env['verifier']['url']+
                 ',PASSPORT_VERIFIER_AUDIENCE='+env['verifier']['url']], '/.well-known/did.json')
    else:
        # Keep the existing private IAM policy, including the correct issuer invoker.
        rollout(['--min-instances=0', '--max-instances=3', '--memory=2Gi', '--cpu=2',
                 '--timeout=120', '--invoker-iam-check'])
    print('Deployed '+args.environment+' '+args.component+' to '+name, flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project', required=True)
    parser.add_argument('--environment', choices=['dev', 'prod'], required=True)
    parser.add_argument('--component', choices=['core', 'frontend', 'issuer', 'verifier'], required=True)
    parser.add_argument('--service', default='__AUTO__')
    parser.add_argument('--image', required=True)
    parser.add_argument('--commit', default='')
    deploy(parser.parse_args())
