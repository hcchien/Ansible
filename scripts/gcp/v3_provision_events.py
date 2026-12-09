#!/usr/bin/env python3
"""Provision missing callback credentials without rotating existing credentials."""
import json
import secrets
import subprocess
from pathlib import Path

manifest = json.loads(Path(__file__).with_name('v3-services.json').read_text())
project = manifest['project']

def cloud(*args, data=None):
    return subprocess.run(['gcloud', *args, '--project='+project, '--quiet'],
                          input=data, check=True, capture_output=True)

existing = json.loads(cloud('secrets', 'list', '--format=json').stdout)
names = {x['name'].split('/')[-1] for x in existing}
for environment, config in manifest['environments'].items():
    name = config['events_secret']
    if name not in names:
        cloud('secrets', 'create', name, '--replication-policy=automatic', '--data-file=-',
              data=secrets.token_urlsafe(48).encode())
    for account in {config['core']['service_account'], config['issuer']['service_account']}:
        cloud('secrets', 'add-iam-policy-binding', name,
              '--member=serviceAccount:'+account, '--role=roles/secretmanager.secretAccessor')
    print(environment+': callback credential ready (value not displayed)', flush=True)
