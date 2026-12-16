#!/usr/bin/env python3
"""Read-only release probes: no accounts, sessions, posts or subscriptions are created."""
import argparse, concurrent.futures, hashlib, json, pathlib, time, urllib.error, urllib.parse, urllib.request
p = argparse.ArgumentParser()
p.add_argument('base'); p.add_argument('--web', action='store_true'); p.add_argument('--output', required=True)
a = p.parse_args(); base = a.base.rstrip('/'); results = []
def request(path, method='GET', body=None, headers=None):
    started = time.monotonic()
    req = urllib.request.Request(base + path, data=None if body is None else json.dumps(body).encode(), method=method,
        headers={'Accept':'application/json', **({'Content-Type':'application/json'} if body is not None else {}), **(headers or {})})
    try:
        response = urllib.request.urlopen(req, timeout=45)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        data = response.read(); status = response.status; meta = dict(response.headers.items())
    results.append({'path':path, 'method':method, 'status':status, 'seconds':round(time.monotonic()-started,3),
        'cache_control':next((v for k,v in meta.items() if k.lower()=='cache-control'), '')})
    print(f'{method} {path}: {status}', flush=True)
    return status, data, results[-1]

def private_check(path, method='GET', body=None):
    status, data, meta = request(path, method, body)
    assert status == 401, (path,status)
    assert json.loads(data)['error'] == 'invalid_hosted_session'
    assert 'no-store' in meta['cache_control']

if a.web:
    assert request('/')[0] == 200
    source = pathlib.Path('/Users/hcchien/code/Ansible/ansible_distribution_frontend/src')
    files = ['appview_client.mjs','forum_data_adapter.mjs','forum_page_renderers.mjs','forum_ui_app.mjs','state_model.mjs','web_i18n.mjs','styles.css']
    for f in files:
        status,data,meta = request('/src/'+f)
        assert status == 200 and hashlib.sha256(data).digest() == hashlib.sha256((source/f).read_bytes()).digest(), f
        assert 'no-store' in meta['cache_control'], f
else:
    for path in ['/health','/readyz']:
        assert request(path)[0] == 200
for path in ['/api/v3/board-subscriptions','/api/v3/home?reader=did:elix:release-check']:
    private_check(path)
private_check('/api/v3/board-subscriptions','POST',{'board_id':'release-check','subscribed':True})
status,data,_ = request('/api/v1/forum-host/boards'); assert status == 200
boards = json.loads(data)['boards']; assert boards
board_id = str(boards[0].get('board_id') or boards[0]['hosted_board_id'])
status,data,_ = request('/api/v1/board-feed?'+urllib.parse.urlencode({'board_id':board_id,'roots_only':'true','content_only':'true','include_engagement':'false','limit':10}))
assert status == 200
assert all(x['entity_type'] in ['thread','murmur','note'] for x in json.loads(data)['items'])
status,data,_ = request('/api/v1/explore?include_engagement=false&limit=10'); assert status == 200
items = json.loads(data)['items']; assert all(x.get('engagement_loaded') is False for x in items)
assert request('/api/v1/home?reader=did:elix:release-check&include_engagement=false&limit=10')[0] == 200
if items:
    targets = [{'entity_type':x['entity_type'],'entity_id':x['entity_id']} for x in items]
    status,data,_ = request('/api/v1/engagement','POST',{'targets':targets}); assert status == 200
    stats = json.loads(data)['items']; assert len(stats) == len(targets)
    assert all(isinstance(x['reaction_count'],int) and isinstance(x['comment_count'],int) for x in stats)
report = {'base':base,'result':'passed','public_boards':len(boards),'light_feed_items':len(items),'checks':results}
pathlib.Path(a.output).write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps({'base':base,'result':'passed','checks':len(results),'boards':len(boards),'items':len(items)}))
