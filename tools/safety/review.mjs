// Run only from the isolated Relay test, using synthetic cookie credentials.
import assert from 'node:assert/strict';
import {createForumDataAdapter} from '../../ansible_distribution_frontend/src/forum_data_adapter.mjs';
import {createSessionLifecycle} from '../../ansible_distribution_frontend/src/session_lifecycle.mjs';
import {renderPageBody} from '../../ansible_distribution_frontend/src/forum_page_renderers.mjs';
import {buildAppViewModel} from '../../ansible_distribution_frontend/src/state_model.mjs';

const base = 'http://127.0.0.1:' + Number(process.env.RELAY_TEST_PORT);
const options = {relayBaseUrl:base, webOrigin:'http://localhost:5173', storage:null,
  fetchImpl: (url, init) => {
    assert.equal(new URL(url).origin, base);
    assert.equal(init.credentials,'same-origin');
    return fetch(url,{...init,redirect:'error',headers:{...init.headers, origin:'http://localhost:5173',
      cookie:'elix_session='+process.env.SYNTHETIC_OPERATOR}});
  }};
const {viewModel:session} = await createSessionLifecycle(options).restore();
assert.ok(session.canReviewSafety && session.canModerate);
const web = createForumDataAdapter(options);
const load = filters => web.loadModerationConsole({sessionViewModel:session,filters});
const notifications = () => web.loadNotifications({sessionViewModel:session});
const render = (pageId,forum)=>renderPageBody(buildAppViewModel({route:{pageId,params:{}},session,forum}));
const inbox = await notifications();
assert.equal(inbox.safetyOpen,1);
assert.match(render('notifications',{notifications:inbox}),/href="#\/moderation"/);
const page = await load({});
const html = render('moderation',page);
assert.match(html,/data-action="safety-decision"/);
assert.match(html,/&lt;script&gt;/);
assert.ok(!html.includes('<script>'));
const [row] = page.moderation.safety.cases;
assert.equal(row.event_type,'block_user');
assert.equal(row.target_ref,'thread:safety-target');
await web.decideSafety({id:row.id,decision:'dismissed',reason:'Synthetic test only'});
assert.equal((await notifications()).safetyOpen,undefined);
const history = await load({view:'history'});
assert.match(render('moderation',history),/Synthetic test only/);
assert.equal(history.moderation.safety.cases[0].id,row.id);
console.log('P12 Web inbox, queue and history passed');
