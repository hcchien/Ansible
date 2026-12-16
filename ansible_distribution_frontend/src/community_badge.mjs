// Client-only preview. No SSR or sharing surface embeds the status.
export async function communityBadge(read) {
  try {
    const response = await read();
    if (response?.community_verified === true && Object.keys(response).length === 1)
      return '社群見證';
  } catch {}
  return '';
}

export function setupWitnessPreview(root, adapter) {
  let generation = 0;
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
      if (state.phase !== 'active') return;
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
    generation++;
    root.replaceChildren();
  };
  return refresh;
}
