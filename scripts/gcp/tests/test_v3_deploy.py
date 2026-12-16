import importlib.util
from pathlib import Path
import unittest
import json
from types import SimpleNamespace
from unittest.mock import patch
spec = importlib.util.spec_from_file_location('deploy', Path(__file__).resolve().parents[1] / 'v3_deploy.py')
deploy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(deploy)

class DeploymentBoundaryTests(unittest.TestCase):
    def test_issuer_candidate_checks_before_traffic(self):
        args = SimpleNamespace(project='elix-498805', environment='dev',
            component='issuer', service='issuer-dev', commit='',
            image='asia-east1-docker.pkg.dev/elix-498805/ansible/issuer:p5-test')
        for failure in ('tag', '/health', '/ready', None):
            with self.subTest(failure=failure):
                traffic = {'revisionName': 'other' if failure == 'tag' else 'new',
                           'tag': deploy.revision_tag(args.image), 'url': 'https://candidate.invalid'}
                current = {'status': {'latestReadyRevisionName': 'new',
                    'latestCreatedRevisionName': 'new', 'traffic': [traffic]}}
                events = []

                def wait(url, expected):
                    self.assertTrue(url.startswith(traffic['url'] + '/'))
                    events.append(url.removeprefix(traffic['url']))
                    if events[-1] == failure:
                        raise RuntimeError('probe failed')

                def run(cmd, **kwargs):
                    if 'update-traffic' in cmd:
                        events.append('traffic')
                    else:
                        self.assertIn('--no-traffic', cmd)

                with patch('builtins.print'), patch.object(deploy.subprocess, 'check_output', return_value=json.dumps(current)), \
                     patch.object(deploy.subprocess, 'run', side_effect=run), \
                     patch.object(deploy, 'wait_for', side_effect=wait):
                    if failure:
                        with self.assertRaises(RuntimeError):
                            deploy.deploy(args)
                        self.assertNotIn('traffic', events)
                    else:
                        deploy.deploy(args)
                        self.assertEqual(events, ['/.well-known/did.json', '/health', '/ready',
                                                  'traffic', 'traffic'])

    def test_production_cannot_select_development_verifier(self):
        with self.assertRaises(ValueError):
            deploy.target('elix-498805', 'prod', 'verifier', 'ansible-zkpassport-verifier-dev')

    def test_candidate_tags_fit_every_existing_service_name(self):
        manifest = json.loads(deploy.MANIFEST.read_text())
        tag = deploy.revision_tag('registry/verifier:8670d818-ab99-445e-b986-468e729df4d0')
        for env in manifest['environments'].values():
            for component in ('core', 'frontend', 'issuer', 'verifier'):
                self.assertLessEqual(len(tag) + len(env[component]['service']), 46)

    def test_provenance_replaces_stale_build_and_commit_labels(self):
        args = deploy.source_label_args('registry/core:build-123', 'a' * 40)
        self.assertIn('gcb-build-id=build-123', args[0])
        self.assertIn('commit-sha=' + 'a' * 40, args[0])
        self.assertIn('--remove-labels=commit-sha', deploy.source_label_args('registry/core:build-123', ''))
        with self.assertRaises(ValueError):
            deploy.source_label_args('registry/core:build-123', 'invalid')

    def test_other_project_is_rejected(self):
        with self.assertRaises(ValueError):
            deploy.target('other', 'prod', 'core')

    def test_environment_isolates_database_and_tokens(self):
        for environment in ('dev', 'prod'):
            _, env, core = deploy.target('elix-498805', environment, 'core')
            self.assertEqual(core['database_secret'], 'relay-'+environment+'-database-url')
            self.assertEqual(core['migration_job'], 'ansible-relay-'+environment+'-migrate')
            self.assertEqual(env['events_secret'], 'v3-verification-events-token-'+environment)
            self.assertEqual(env['issuer']['service'], 'issuer-'+environment)

if __name__ == '__main__':
    unittest.main()
