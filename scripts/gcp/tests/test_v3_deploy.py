import importlib.util
from pathlib import Path
import unittest
spec = importlib.util.spec_from_file_location('deploy', Path(__file__).resolve().parents[1] / 'v3_deploy.py')
deploy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(deploy)

class DeploymentBoundaryTests(unittest.TestCase):
    def test_production_cannot_select_development_verifier(self):
        with self.assertRaises(ValueError):
            deploy.target('elix-498805', 'prod', 'verifier', 'ansible-zkpassport-verifier-dev')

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
