// Private account surface. No SSR or sharing surface embeds the status.
export async function communityBadge(read) {
  try {
    const response = await read();
    if (response?.community_verified === true && Object.keys(response).length === 1)
      return '社群見證';
  } catch {}
  return '';
}

export function setupWitnessPreview(root, adapter) {
  let generation = 0,
    expiry;
  const now = adapter.now ?? (() => Math.floor(Date.now() / 1000));
  root.setAttribute('aria-live', 'polite');
  root.setAttribute('aria-atomic', 'true');
  const refresh = async () => {
    const id = ++generation;
    root.textContent = '正在確認社群見證狀態…';
    try {
      const state = await adapter.me();
      if (id !== generation) return;
      const info = document.createElement('p');
      info.textContent =
        '社群見證由兩位有效 Lv.2 帳號分別確認，無法保證唯一真人。這不會改變你的等級、權限或排序。請用手機申請。';
      root.replaceChildren(info);
      const details = document.createElement('p');
      const format = (ts) => new Date(ts * 1000).toLocaleString();
      root.append(details);
      if (state.phase !== 'active') {
        details.textContent =
          {
            pending: `見證進度 ${state.progress}/2，請於 ${format(state.until)} 前在手機完成。`,
            review: '資格複核中，暫停顯示。',
            cooldown: `資格已失效，冷卻至 ${format(state.until)}。`,
          }[state.phase] ?? '尚未取得社群見證憑證。';
        if (state.phase !== 'review') return;
      } else {
        const vc = state.credential;
        details.textContent = `社群見證憑證 · 簽章已驗證 · ${state.public ? '已同意公開徽章' : '僅自己可見'}`;
        const list = document.createElement('dl');
        for (const [label, value] of [
          ['簽發者', vc.issuer],
          ['簽發時間', format(vc.valid_from)],
          ['最晚到期日', format(vc.valid_until)],
        ]) {
          const dt = document.createElement('dt'),
            dd = document.createElement('dd');
          dt.textContent = label;
          dd.textContent = value;
          list.append(dt, dd);
        }
        const validity = document.createElement('p');
        validity.textContent = '任一人撤回見證，憑證立即失效。到期後需要兩人重新見證。';
        root.append(list, validity);
        const expire = () => {
          if (id !== generation) return;
          const ms = (vc.valid_until - now()) * 1000;
          if (ms <= 0) {
            refresh.invalidate();
            root.textContent = '憑證已到期，請重新確認。';
          } else expiry = setTimeout(expire, Math.min(ms, 2147483647));
        };
        clearTimeout(expiry);
        expire();
      }
      const label = state.public === true ? await communityBadge(adapter.read) : '';
      if (id !== generation) return;
      const badge = document.createElement('strong');
      badge.textContent = label;
      root.append(badge);
      for (const [name, op] of [
        [
          state.public ? '隱藏社群見證' : '公開社群見證',
          () => adapter.visibility(!state.public, state.version),
        ],
        ['撤銷資格', () => adapter.revoke(state.version)],
      ]) {
        if (state.phase === 'review' && name !== '撤銷資格') continue;
        const button = document.createElement('button');
        button.type = 'button';
        button.style.cssText =
          'min-height:44px;max-width:100%;margin:4px;font:inherit;white-space:normal';
        button.textContent = name;
        button.onclick = async () => {
          if (id !== generation) return;
          if (name === '撤銷資格' && !confirm('撤銷後名額與裝置將冷卻 30 天，確定撤銷？')) return;
          const operation = ++generation;
          root.textContent = '正在更新社群見證…';
          try {
            await op();
            if (operation === generation) {
              await refresh();
              if (generation === operation + 1) root.querySelector('button')?.focus();
            }
          } catch {
            if (operation === generation) root.textContent = '暫時無法確認，請重新載入。';
          }
        };
        root.append(button);
      }
    } catch {
      if (id === generation) root.textContent = '暫時無法確認，請重新載入。';
    }
  };
  refresh.invalidate = () => {
    clearTimeout(expiry);
    generation++;
    root.replaceChildren();
  };
  return refresh;
}
