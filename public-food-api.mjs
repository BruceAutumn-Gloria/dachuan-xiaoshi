import {answerFoodSearch} from './deepseek-search.mjs';
import {writeProviderMetric} from './provider-monitor.mjs';
import {cloudModelId} from './deepseek-pro.mjs';
import {chatHistoryContext, completedChatReceipt, replayChatReceipt} from './chat-history.mjs';

const pagesOrigin = 'https://bruceautumn-gloria.github.io';

// Each bucket stores a salted, hourly digest of the address supplied by the edge.
export async function admitSearch(request, env, now = Date.now()) {
  const db = env.DB;
  const ip = request.headers.get('CF-Connecting-IP') || 'shared';
  if (!db || !env.LOCAL_AUTH_PEPPER) throw new Error('rate_storage');
  const minute = Math.floor(now / 60000);
  const value = [env.LOCAL_AUTH_PEPPER, Math.floor(minute / 60), ip].join('|');
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  const client = Array.from(new Uint8Array(hash).slice(0, 16), x=>x.toString(16).padStart(2,'0')).join('');
  const claim = db.prepare(`INSERT INTO dc_food_search_burst (bucket, client, used) VALUES (?, ?, 1)
    ON CONFLICT(bucket, client) DO UPDATE SET used=dc_food_search_burst.used+1 WHERE dc_food_search_burst.used < 8`).bind(minute, client);
  const [, receipt] = await db.batch([
    db.prepare('DELETE FROM dc_food_search_burst WHERE bucket < ?').bind(minute - 2), claim,
  ]);
  return Boolean(receipt.meta?.changes);
}

function validHistory(history) {
  return Array.isArray(history) && history.length <= 12 && history.every(
    m => m && ['user', 'assistant'].includes(m.role) && typeof m.content === 'string' && m.content.length <= 4000
  );
}

const campusChoices=['望江校区','华西校区','江安校区'];
const stringFilters=new Set(['campus','scope','place','area','meal','cuisine','category','goal','method','priceBasis','portion','distanceKind','sort']);
const numericFilters=new Set(['minPrice','maxPrice','distanceM']);
const booleanFilters=new Set(['fitness','strictMin','strictMax','priceInferred','venueOnly','dishOnly','fullMeal','campusRestaurant','weightedOnly']);
const listFilters=new Set(['tastes','groups','excluded','excludedDishes','excludedTastes','excludedCuisines','terms','unsupported']);
function validPreferences(value) {
  return value==null || Array.isArray(value) && value.length<=12 &&
    value.every(v=>typeof v==='string' && v.trim().length>0 && v.length<=128);
}
function validFilterMap(value) {
  if (value==null) return true;
  if (typeof value!=='object' || Array.isArray(value)) return false;
  return Object.entries(value).every(([k,v])=>{
    if (stringFilters.has(k)) return v===null || typeof v==='string' && v.length<=160;
    if (numericFilters.has(k)) return v===null || Number.isFinite(v) && v>=0 && v<=1000000;
    if (booleanFilters.has(k)) return v===null || typeof v==='boolean';
    if (listFilters.has(k)) return v===null || Array.isArray(v) && v.length<=15 && v.every(t=>typeof t==='string' && t.length<=160);
    return false;
  });
}

export async function handleFoodSearch(request, env, data, readInput) {
  const origin = request.headers.get('Origin');
  const allowed = !origin || origin === new URL(request.url).origin || origin === pagesOrigin;
  const headers = new Headers({'Cache-Control':'no-store','Vary':'Origin','X-Content-Type-Options':'nosniff'});
  const reply = (status, error) => Response.json({error}, {status, headers});
  if (!allowed || (!origin && request.headers.get('Sec-Fetch-Site') === 'cross-site'))
    return reply(403, '请通过大川小食页面提问。');
  if (origin) headers.set('Access-Control-Allow-Origin', origin);
  headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
  headers.set('Access-Control-Allow-Headers', 'Content-Type');
  if (request.method === 'OPTIONS') return new Response(null, {status:204, headers});
  if (request.method !== 'POST') return reply(405, '请使用对话窗口提交问题。');
  if (!/^application\/json(?:\s*;|$)/i.test(request.headers.get('Content-Type') || '')) return reply(415, '请以 JSON 格式提交问题。');
  let input;
  try { input = await readInput(request, 32768); }
  catch { return reply(400, '问题太长或格式无效。'); }
  const prompt = typeof input?.prompt === 'string' ? input.prompt.trim() : '';
  const history = input?.history ?? [];
  if (!prompt || prompt.length > 1200 || !validHistory(history)) return reply(400, '请输入 1 至 1200 字的问题，并缩短对话记录后重试。');
  if ([prompt,...history.map(m=>m.content)].some(s=>/\bsk-[a-zA-Z0-9_-]{20,}/.test(s))) return reply(400, '请移除对话中的 API 密钥后再提交。');
  const campus=input.campus, filters=input.filters??input.patch, previousConstraints=input.previousConstraints;
  const webSearch=input.webSearch??input.search, thinking=input.thinking;
  const {favorites,preferredTags}=input;
  if (!validPreferences(favorites) || !validPreferences(preferredTags)) return reply(400,'偏好选项格式无效。');
  if (campus!=null && !campusChoices.includes(campus) || !validFilterMap(filters) || !validFilterMap(previousConstraints) ||
      webSearch!=null && typeof webSearch!=='boolean' || thinking!=null && typeof thinking!=='boolean')
    return reply(400,'校区、筛选条件或搜索选项格式无效。');
  let historyContext;
  try {
    historyContext=await chatHistoryContext(request,env,input,prompt,{kind:'food',thinking:thinking===true,search:webSearch!==false});
  } catch (err) {
    const status=[400,403,409].includes(err?.status)?err.status:503;
    return reply(status,status===503?'暂时无法读取对话记录，请稍后重试。':'会话或回合标识无效、无权访问或与原提问不一致。');
  }
  if (historyContext?.setCookie) headers.set('Set-Cookie',historyContext.setCookie);
  const prior=replayChatReceipt(historyContext);
  if (prior) return Response.json(prior,{headers});
  try {
    if (!await admitSearch(request, env)) {
      headers.set('Retry-After', '60');
      return reply(429, '提问太密集，请稍等一分钟再试。');
    }
  } catch { return reply(503, '搜索服务暂时不可用，请稍后重试。'); }
  // A planning/selection pair is one metered request. Never send prompts, answers,
  // chosen records, user identifiers or preference labels to the usage table.
  let started=null,usage,code='ok';
  try {
    let result;
    try {
      result=await answerFoodSearch({...data,signal:request.signal,siteOrigin:new URL(request.url).origin,
        prompt,history,env,campus,filters,previousConstraints,webSearch,thinking,favorites,preferredTags,
        onProviderStart:()=>{started=Date.now();},onUsage:value=>{usage=value;},onProviderFailure:value=>{code=value;}});
    } catch (error) {
      code=request.signal.aborted?'deepseek_aborted':'deepseek_upstream';
      throw error;
    } finally {
      if(started!==null)await writeProviderMetric(env.DB,cloudModelId,code,Date.now()-started,usage);
    }
    return Response.json(await completedChatReceipt(historyContext,result), {headers});
  } catch (e) {
    const safe = [400, 402, 408, 422, 429, 502, 503, 504].includes(e?.status);
    return reply(safe ? e.status : 502, safe ? e.message : 'DeepSeek 暂时无法完成搜索，请重试。');
  }
}

const escapeHTML = s => String(s ?? '').replace(/[&<>"']/g, x=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x]));

export function menuEvidence(request, catalog) {
  if (!['GET','HEAD'].includes(request.method)) return new Response(null,{status:405});
  const id = new URL(request.url).searchParams.get('id');
  const row = catalog.find(r => r.id === id);
  if (!row) return new Response('未找到这条菜单记录。',{status:404});
  const price = !row.referenceOnly && typeof row.price === 'number' ? '¥' + row.price + (row.unit ? '／'+row.unit : '') : '未记录';
  const fields = [['地点',[row.campus,row.scope,row.place].filter(Boolean).join(' · ')],['采集来源',row.source],['记录日期',row.updated],['记录价格',price],['供应时段',(row.meals || []).join('、')]];
  const content = '<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'+escapeHTML(row.name)+' · 大川小食菜单记录</title><style>body{margin:0;background:#f6f7f3;color:#1e3428;font:17px/1.7 system-ui,sans-serif}main{box-sizing:border-box;width:min(100%,38rem);margin:8vh auto;padding:2rem}a{color:#265943}dt{color:#59695f}dd{margin:0 0 1rem;font-weight:600}small{color:#59695f}</style><main><a href="/">大川小食</a><h1>'+escapeHTML(row.name)+'</h1><dl>'+fields.map(([k,v])=>'<dt>'+escapeHTML(k)+'</dt><dd>'+escapeHTML(v || '未记录')+'</dd>').join('')+'</dl><small>菜单采集记录，仅作参考。当天供应和售价以窗口或门店为准。</small></main></html>';
  return new Response(request.method==='HEAD'?null:content,{headers:{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-cache','X-Content-Type-Options':'nosniff'}});
}
