import assert from 'node:assert/strict';
import { createLazyReportDialog } from '../src/lazy_report_dialog.mjs';
import { setCurrentLocale } from '../src/web_i18n.mjs';

setCurrentLocale('zh-Hant');

class Element {
  constructor(tag, doc) {
    this.tagName = tag;
    this.ownerDocument = doc;
    this.children = [];
    this.dataset = {};
    this.attributes = {};
    this.listeners = new Map();
    this.isConnected = true;
  }
  set id(value) { this.attributes.id = value; }
  setAttribute(key, value) { this.attributes[key] = value; }
  addEventListener(type, fn) {
    if (!this.listeners.has(type)) this.listeners.set(type, []);
    this.listeners.get(type).push(fn);
  }
  emit(type, event = {}) {
    event.preventDefault ??= () => { event.defaultPrevented = true; };
    for (const fn of this.listeners.get(type) ?? []) fn(event);
  }
  append(...nodes) {
    for (const node of nodes) { node.parent = this; this.children.push(node); }
  }
  replaceChildren(...nodes) { this.children = []; this.append(...nodes); }
  remove() {
    if (this.parent) this.parent.children = this.parent.children.filter(n => n !== this);
    this.isConnected = false;
  }
  showModal() { this.open = true; }
  close() { this.open = false; }
  focus() { this.ownerDocument.activeElement = this; }
  closest() { return this.menu ?? null; }
  all() { return [this, ...this.children.flatMap(n => n.all())]; }
}

function setup() {
  const doc = {
    createElement(tag) { return new Element(tag, doc); },
  };
  doc.body = new Element('body', doc);
  const root = new Element('div', doc);
  const trigger = new Element('button', doc);
  trigger.dataset = { action: 'open-report', targetKind: 'thread', targetRef: 't-1', boardId: 'general', reportName: 'Original' };
  trigger.menu = { open: true };
  root.querySelector = () => ({ dataset: { theme: 'dark' } });
  root.querySelectorAll = () => [trigger];
  let session = { authenticated: true, subjectDid: 'alice' };
  const location = { hash: '#/thread/1', reloads: 0, reload() { this.reloads++; } };
  const calls = [];
  const opened = [];
  const lifecycle = [];
  const module = {
    createReportDialog() {
      lifecycle.push('create');
      return {
        openFrom(el) { opened.push({ ...el.dataset }); },
        sync() {},
        finishLoginRoute() { lifecycle.push('finish'); },
        reset() { lifecycle.push('reset'); },
        destroy() { lifecycle.push('destroy'); },
        isPendingLogin() { return false; },
      };
    },
  };
  const load = attempt => new Promise((resolve, reject) => calls.push({ attempt, resolve, reject }));
  const dialog = createLazyReportDialog({
    root, windowLike: { location }, getSession: () => session, route: () => location.hash,
  }, load);
  const tick = () => new Promise(resolve => setImmediate(resolve));
  const loading = () => doc.body.children;
  const action = name => doc.body.all().find(el => el.attributes['data-report-loading-action'] === name);
  return {
    doc, root, trigger, location, calls, opened, lifecycle, module, dialog, tick, loading, action,
    setSession(value) { session = value; },
  };
}

{
  const x = setup();
  x.dialog.sync();
  x.dialog.finishLoginRoute();
  await x.tick();
  assert.equal(x.calls.length, 0, 'No loading before the first report action');
  const first = x.dialog.openFrom(x.trigger);
  await x.tick();
  assert.equal(x.calls.length, 1);
  assert.equal(x.calls[0].attempt, 0);
  assert.equal(x.trigger.menu.open, false);
  assert.equal(x.loading().length, 1);
  assert.equal(x.loading()[0].attributes['aria-busy'], 'true');
  assert.equal(x.loading()[0].dataset.theme, 'dark');
  assert.ok(x.loading()[0].all().some(el => el.attributes.role === 'status'));
  await x.dialog.openFrom(x.trigger);
  assert.equal(x.calls.length, 1, 'Repeated clicks share the pending open');

  x.trigger.dataset.reportName = 'Changed after rerender';
  x.calls[0].reject(new Error('404'));
  await first;
  assert.equal(x.loading()[0].attributes['aria-busy'], 'false');
  assert.ok(x.loading()[0].all().some(el => el.attributes.role === 'alert'));
  assert.equal(x.location.reloads, 0, 'Failure must not reload automatically');
  x.action('reload').emit('click');
  assert.equal(x.location.reloads, 1);

  const retry = x.action('retry');
  retry.emit('click');
  retry.emit('click');
  await x.tick();
  assert.equal(x.calls.length, 2);
  assert.ok(x.calls[1].attempt > 0, 'Retry uses a fresh module URL');
  x.calls[1].resolve(x.module);
  await x.tick();
  assert.equal(x.loading().length, 0);
  assert.equal(x.opened.length, 1);
  assert.equal(x.opened[0].reportName, 'Original');

  x.dialog.openFrom(x.trigger);
  assert.equal(x.opened.length, 2);
  assert.equal(x.calls.length, 2, 'Later opens reuse the loaded dialog');
  x.dialog.finishLoginRoute();
  x.dialog.reset();
  x.dialog.destroy();
  assert.deepEqual(x.lifecycle, ['create', 'finish', 'reset', 'destroy']);
}

for (const cancel of ['button', 'escape', 'reset', 'destroy', 'account', 'route']) {
  const x = setup();
  const opening = x.dialog.openFrom(x.trigger);
  await x.tick();
  if (cancel === 'button') {
    x.action('cancel').emit('click');
    assert.equal(x.doc.activeElement, x.trigger);
  } else if (cancel === 'escape') {
    x.loading()[0].emit('cancel');
    assert.equal(x.doc.activeElement, x.trigger);
  } else if (cancel === 'reset' || cancel === 'destroy') {
    x.dialog[cancel]();
  } else if (cancel === 'account') {
    x.setSession({ authenticated: true, subjectDid: 'bob' });
  } else if (cancel === 'route') {
    x.location.hash = '#/other';
    x.dialog.sync();
  }
  x.calls[0].resolve(x.module);
  await opening;
  assert.equal(x.opened.length, 0, cancel + ' must prevent a late dialog from opening');
  assert.equal(x.loading().length, 0);
}

{
  const x = setup();
  const opening = x.dialog.openFrom(x.trigger);
  await x.tick();
  x.calls[0].reject(new Error('offline'));
  await opening;
  x.action('cancel').emit('click');
  const again = x.dialog.openFrom(x.trigger);
  await x.tick();
  assert.ok(x.calls[1].attempt > 0);
  x.calls[1].resolve(x.module);
  await again;
  assert.equal(x.opened.length, 1);
}

{
  setCurrentLocale('en');
  const x = setup();
  const opening = x.dialog.openFrom(x.trigger);
  assert.ok(x.loading()[0].all().some(el => el.textContent === 'Loading report dialog…'));
  await x.tick();
  x.calls[0].resolve(x.module);
  await opening;
  setCurrentLocale('zh-Hant');
}

console.log('ok - lazy report dialog');
