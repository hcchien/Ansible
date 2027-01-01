import { MISINFO } from './report_client.mjs';
import { t } from './web_i18n.mjs';

export function reportSignalLabel(code, signal) {
  return t('report.u3.' + (code === MISINFO ? 'misinfo.' : 'ai.') + signal);
}
