import assert from 'node:assert/strict';
import {renderPageBody} from '../src/forum_page_renderers.mjs';
import {buildAppViewModel,PAGE_IDS} from '../src/state_model.mjs';
import {createForumDataAdapter,buildThreadsFromFeed} from '../src/forum_data_adapter.mjs';
import {fetchTimelineFeed,searchPublicContent,fetchBoardFeed} from '../src/appview_client.mjs';
const session={authenticated:true,authRail:'v3_hosted',subjectDid:'did:viewer',capabilities:{canReact:true,canEdit:true,canDelete:true}};
const card={entity_type:'murmur',entity_id:'idea',payload:{content:'Body'},comment_count:3,reaction_count:2,
 my_reaction:{id:'mine',revision:'pub-current',authorDid:'did:viewer',reactionType:'happy'}};
const render=(item,s=session)=>renderPageBody(buildAppViewModel({route:{pageId:PAGE_IDS.home,params:{}},session:s,forum:{publicFeed:{items:[item]}}}));
let html=render(card);
const link=html.match(/<a class="timeline-reply-link[\s\S]*?<\/a>/)[0];
assert.match(link,/<span class="c">3<\/span>/);
assert.match(link,/width="20" height="20"/);
assert.doesNotMatch(link,/>Reply<|>回覆</);
assert.match(link,/aria-label=/);
assert.match(html,/<span class="c">2<\/span>/);
assert.match(html,/data-target-type="murmur"/);
assert.match(html,/data-existing-id="mine" data-revision="pub-current"/);
assert.match(html,/data-reaction-type="happy" aria-pressed="true"/);
assert.doesNotMatch(html,/data-reaction-type="remove"/);
html=render({...card,comment_count:0,reaction_count:0,my_reaction:null});
assert.equal((html.match(/<span class="c">0<\/span>/g)||[]).length,2);
assert.doesNotMatch(html,/data-reaction-type="remove"/);
assert.doesNotMatch(render(card,{authenticated:false}),/data-action="react"/);
assert.match(render({...card,comment_count:undefined,reaction_count:undefined}),/<span class="c">–<\/span>/);
const calls=[];
const adapter=createForumDataAdapter({relayBaseUrl:'https://relay.example',storage:null,fetchImpl:async(url,init)=>{
 calls.push({url,...init,body:JSON.parse(init.body)});
 return new Response(JSON.stringify({accepted:true,publication_id:'pub-new',entity_id:'mine'}),{status:200});
}});
for (const type of ['note','murmur','comment']) {
 await adapter.submitReaction({targetType:type,targetId:'target',reactionType:'happy',sessionViewModel:session});
 assert.equal(calls.at(-1).body.payload.targetType,type);
}
await adapter.submitReaction({targetType:'note',targetId:'target',reactionType:'angry',existingId:'mine',expectedPreviousRevision:'pub-current',sessionViewModel:session});
assert.equal(calls.at(-1).method,'PATCH');
assert.equal(calls.at(-1).body.expected_revision,'pub-current');
await adapter.submitReaction({targetType:'note',targetId:'target',reactionType:null,existingId:'mine',expectedPreviousRevision:'pub-new',sessionViewModel:session});
assert.equal(calls.at(-1).method,'DELETE');
assert.ok(calls.every(c=>c.credentials==='same-origin'));
let lastUrl;
const read=async url=>{lastUrl=new URL(url);return new Response('{"items":[],"posts":[]}');};
await fetchTimelineFeed({appViewBaseUrl:'https://relay.example',viewerDid:session.subjectDid,fetchImpl:read});
assert.equal(lastUrl.pathname,'/api/v1/explore');
assert.equal(lastUrl.searchParams.get('viewer'),session.subjectDid);
assert.equal(lastUrl.searchParams.has('reader'),false);
await searchPublicContent({appViewBaseUrl:'https://relay.example',viewerDid:session.subjectDid,query:'Body',fetchImpl:read});
assert.equal(lastUrl.searchParams.get('viewer'),session.subjectDid);
console.log('ok - compact real counts, accessible icon-only actions, current reaction mutations and viewer hint');

// Board summaries retain server aggregates even when the reply page is partial.
const [boardThread] = buildThreadsFromFeed([{...card,entity_type:'thread',entity_id:'topic',
 publication_id:'signed-topic',op_id:'signed-topic',board_id:'general',author_did:'did:author',
 payload:{title:'Board title',content:'Board body'},comment_count:7,reaction_count:4}]);
assert.equal(boardThread.replyCount,7);
assert.equal(boardThread.reactionCount,4);
const boardHtml = renderPageBody(buildAppViewModel({route:{pageId:PAGE_IDS.board,params:{boardId:'general'}},
 session,forum:{board:{id:'general',slug:'general',title:'General'},threads:[boardThread]}}));
assert.match(boardHtml,/standalone-content-card timeline-item/);
assert.match(boardHtml,/Board body/);
assert.match(boardHtml,/<span class="c">7<\/span>/);
assert.match(boardHtml,/<span class="c">4<\/span>/);
assert.match(boardHtml,/data-existing-id="mine" data-revision="pub-current"/);
assert.match(boardHtml,/data-target-type="thread"/);
assert.match(boardHtml,/href="#\/boards\/general\/threads\/topic"/);
assert.doesNotMatch(boardHtml,/board-thread-avatar|board-thread-status/);
await fetchBoardFeed({appViewBaseUrl:'https://relay.example',boardId:'general',viewerDid:session.subjectDid,fetchImpl:read});
assert.equal(lastUrl.searchParams.get('viewer'),session.subjectDid);
console.log('ok - board cards share compact actions and preserve server counts and current reaction');


const boards=[{id:'298',legacyHostedBoardId:'general',slug:'general',title:'城市與日常'}];
for (const boardId of ['298','general']) {
 const mixed=renderPageBody(buildAppViewModel({route:{pageId:PAGE_IDS.home,params:{}},session,
  forum:{boards,publicFeed:{items:[{...card,board_id:boardId,entity_type:'thread',entity_id:'topic',payload:{title:'Board title',content:'Board body'}},card]}}}));
 assert.equal((mixed.match(/class="post-board-source"/g)||[]).length,1);
 assert.match(mixed,/class="post-board-source" href="#\/boards\/298"/);
 assert.match(mixed,/城市與日常/);
 assert.doesNotMatch(mixed,/timeline-item-body[^>]*>[\s]*<h2[^>]*style=/);
}
assert.match(render({...card,board_id:'unknown-board'}),/Board · unknown-board|看板 · unknown-board/);
assert.doesNotMatch(render(card),/post-board-source/);
const escapedBoard=renderPageBody(buildAppViewModel({route:{pageId:PAGE_IDS.home,params:{}},session,
 forum:{boards:[{id:'298',title:'<script>bad</script>'}],publicFeed:{items:[{...card,board_id:'298'}]}}}));
assert.match(escapedBoard,/&lt;script&gt;bad&lt;\/script&gt;/);
assert.doesNotMatch(escapedBoard,/<script>/);
assert.doesNotMatch(boardHtml,/post-board-source/);
const profileHtml=renderPageBody(buildAppViewModel({route:{pageId:PAGE_IDS.profile,params:{did:'did:author'}},session,
 forum:{boards,profile:{did:'did:author'},profilePosts:[{type:'discussion',id:'topic',threadId:'topic',boardId:'general',title:'Board title',body:'Board body',authorDid:'did:author'}]}}));
assert.match(profileHtml,/standalone-content-card timeline-item/);
assert.match(profileHtml,/class="timeline-item-body"/);
assert.match(profileHtml,/城市與日常/);
assert.match(profileHtml,/Board body/);
console.log('ok - shared cards resolve board aliases, escape labels and never label personal posts as board content');
