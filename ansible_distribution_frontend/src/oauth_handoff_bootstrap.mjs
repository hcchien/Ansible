import { captureOAuthHandoff } from './oauth_native_handoff.mjs';
const root = document.querySelector('#forum-root');
try {
  const result = captureOAuthHandoff({ windowLike: window, storage: sessionStorage });
  if (result.kind === 'web') {
    await import('/runtime-config.js');
    await import('./main.mjs');
  } else if (result.kind === 'authorize') {
    window.location.replace(result.url);
  } else {
    const heading = document.createElement('h1');
    heading.textContent = '返回 Elix 完成驗證 / Return to Elix';
    const description = document.createElement('p');
    description.textContent = '請返回剛剛開始驗證的 App。 / Return to the app where you started verification.';
    const button = document.createElement('button');
    button.className = 'primary-action';
    button.textContent = '開啟 Elix App / Open Elix';
    button.addEventListener('click', () => window.location.assign(result.url));
    root.replaceChildren(heading, description, button);
  }
} catch {
  root.textContent = '驗證連結已失效，請回 App 重新開始。 / This verification link is invalid or expired. Return to the app and try again.';
}
