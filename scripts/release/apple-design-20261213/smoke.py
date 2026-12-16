import concurrent.futures,hashlib,json,pathlib,sys,urllib.request
base=sys.argv[1].rstrip('/')
record=pathlib.Path(sys.argv[2])
source=pathlib.Path('/Users/hcchien/code/Ansible/ansible_distribution_frontend/src')
comment_id='f62c47d9-daa8-4951-9e74-68cf2dba65c2'
paths=['/','/src/styles.css','/src/page_routes.mjs','/src/forum_page_renderers.mjs','/src/forum_ui_app.mjs','/src/forum_shell_renderer.mjs',f'/api/v3/content/comment/{comment_id}']
def probe(path):
 with urllib.request.urlopen(base+path,timeout=45) as response:
  data=response.read();status=response.status;cache=response.headers.get('Cache-Control','')
  assert status==200,(path,status)
  if path.startswith('/src/'):
   assert hashlib.sha256(data).digest()==hashlib.sha256((source/path.rsplit('/',1)[-1]).read_bytes()).digest(),path
   assert 'no-store' in cache,(path,cache)
  if path.startswith('/api/'):
   item=json.loads(data)['content']
   assert item['entity_type']=='comment' and item['entity_id']==comment_id
   assert item['thread_id']=='f84b2d67-dffb-44af-92ed-2fc71939f551'
  print(f'{path}: {status}',flush=True)
  return {'path':path,'status':status,'cache_control':cache}
with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
 checks=list(pool.map(probe,paths))
record.write_text(json.dumps({'base':base,'result':'passed','checks':checks},indent=2)+'\n')
print('All seven checks passed.')
