'use strict';

// 同时托管 Flutter Web 构建与抖音同源代理。
// 浏览器只访问本服务（默认 0.0.0.0，支持局域网设备访问），由此处为抖音请求补齐 Referer、Cookie 与媒体转发，
// 从而避开 ttwid、aweme 接口和视频 CDN 的 CORS 限制。

const http = require('node:http');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { Readable } = require('node:stream');

const ROOT = path.resolve(__dirname, '..', 'build', 'web');
const PORT = Number(process.env.PORT || 8080);
const HOST = process.env.HOST || '0.0.0.0';
const UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

let ttwid = '';
let ttwidExpiry = 0;

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.otf': 'font/otf',
  '.ttf': 'font/ttf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.mp4': 'video/mp4',
};

function cors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Headers', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET,HEAD,POST,OPTIONS');
  res.setHeader(
    'Access-Control-Expose-Headers',
    'Content-Length,Content-Range,Accept-Ranges,Location,x-douyin-cookies,x-ms-token,' +
      'x-tt-verify-passport-decision,x-vc-bdturing-parameters,x-ware-csrf-token,' +
      'bd-ticket-guard-server-data',
  );
}

function json(res, status, body) {
  cors(res);
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
  });
  res.end(JSON.stringify(body));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on('data', (chunk) => chunks.push(chunk));
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

function cookieValue(setCookies) {
  for (const cookie of setCookies) {
    const match = cookie.match(/ttwid=([^;,\s]+)/);
    if (match) return decodeURIComponent(match[1]);
  }
  return '';
}

async function ensureTtwid(force = false) {
  if (!force && ttwid && Date.now() < ttwidExpiry) return ttwid;
  const response = await fetch('https://ttwid.bytedance.com/ttwid/union/register/', {
    method: 'POST',
    headers: {
      'User-Agent': UA,
      'Content-Type': 'application/json',
      Referer: 'https://www.douyin.com/',
    },
    body: JSON.stringify({
      region: 'cn',
      aid: 1768,
      needFid: false,
      service: 'www.ixigua.com',
      migrate_info: { ticket: '', source: 'node' },
      cbUrlProtocol: 'https',
      union: true,
    }),
    signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) {
    throw new Error(`ttwid register HTTP ${response.status}`);
  }
  const headers = response.headers;
  const cookies =
    typeof headers.getSetCookie === 'function'
      ? headers.getSetCookie()
      : [headers.get('set-cookie') || ''];
  let token = cookieValue(cookies);
  if (!token) {
    const body = await response.text();
    token = body.match(/ttwid=([^;,\s"]+)/)?.[1] || '';
  }
  if (!token) throw new Error('ttwid register returned no token');
  ttwid = token;
  ttwidExpiry = Date.now() + 6 * 3600 * 1000;
  return ttwid;
}

function mediaHostAllowed(target) {
  const host = target.hostname.toLowerCase();
  return (
    host === 'douyin.com' ||
    host.endsWith('.douyin.com') ||
    host.endsWith('.douyinpic.com') ||
    host.endsWith('.douyinvod.com') ||
    host.endsWith('.douyincdn.com') ||
    host.endsWith('.douyinlive.com') ||
    host.endsWith('.bytecdntp.com') ||
    host.endsWith('.pstatp.com') ||
    host.endsWith('.zjcdn.com') ||
    host.endsWith('.byteimg.com') ||
    host.endsWith('.bytedance.com') ||
    host.endsWith('.ixigua.com') ||
    host.endsWith('.snssdk.com')
  );
}

async function handleTtwid(res) {
  const token = await ensureTtwid(true);
  cors(res);
  res.writeHead(200, {
    'content-type': 'text/plain; charset=utf-8',
    'cache-control': 'no-store',
    'set-cookie': `ttwid=${encodeURIComponent(token)}; Path=/; SameSite=Lax`,
  });
  res.end(`ttwid=${token};`);
}

async function handleWebid(req, res, url) {
  const upstream = await fetch(
    `https://mcs.zijieapi.com/webid${url.search}`,
    {
      method: req.method,
      headers: {
        'User-Agent': UA,
        'Content-Type': 'application/json',
        Referer: 'https://www.douyin.com/',
      },
      body: req.method === 'GET' ? undefined : await readBody(req),
      signal: AbortSignal.timeout(15000),
    },
  );
  cors(res);
  res.writeHead(upstream.status, {
    'content-type': upstream.headers.get('content-type') || 'application/json',
    'cache-control': 'no-store',
  });
  res.end(Buffer.from(await upstream.arrayBuffer()));
}

async function handleResolve(req, res, url) {
  const value = url.searchParams.get('url') || '';
  let target;
  try {
    target = new URL(value);
  } catch {
    target = null;
  }
  if (
    !target ||
    !['http:', 'https:'].includes(target.protocol) ||
    !(
      target.hostname === 'douyin.com' ||
      target.hostname.endsWith('.douyin.com') ||
      target.hostname.endsWith('.iesdouyin.com')
    )
  ) {
    json(res, 400, { error: '只允许解析抖音短链接' });
    return;
  }
  const upstream = await fetch(target, {
    redirect: 'follow',
    headers: {
      'User-Agent': UA,
      Accept: 'text/html,application/xhtml+xml',
      Referer: 'https://www.douyin.com/',
    },
    signal: AbortSignal.timeout(20000),
  });
  await upstream.body?.cancel();
  json(res, 200, { url: upstream.url });
}

async function handleMedia(req, res, url) {
  const value = url.searchParams.get('url') || '';
  let target;
  try {
    target = new URL(value);
  } catch {
    target = null;
  }
  if (!target || !['http:', 'https:'].includes(target.protocol) || !mediaHostAllowed(target)) {
    json(res, 400, { error: '媒体地址不在允许的抖音域名内' });
    return;
  }
  const headers = {
    'User-Agent': UA,
    Referer: 'https://www.douyin.com/',
    Accept: '*/*',
    // 必须保持原始字节流，否则 content-length 与解压后长度不符会让播放器截断。
    'Accept-Encoding': 'identity',
  };
  if (req.headers.range) headers.Range = req.headers.range;
  const upstream = await fetch(target, {
    headers,
    redirect: 'follow',
    signal: AbortSignal.timeout(30000),
  });
  cors(res);
  const out = {
    'content-type': upstream.headers.get('content-type') || 'video/mp4',
    'accept-ranges': upstream.headers.get('accept-ranges') || 'bytes',
    'cache-control': upstream.headers.get('cache-control') || 'no-store',
  };
  for (const name of [
    'content-length',
    'content-range',
    'last-modified',
    'etag',
  ]) {
    const value = upstream.headers.get(name);
    if (value) out[name] = value;
  }
  res.writeHead(upstream.status, out);
  if (!upstream.body) {
    res.end();
    return;
  }
  const stream = Readable.fromWeb(upstream.body);
  stream.on('error', () => res.destroy());
  res.on('close', () => stream.destroy());
  stream.pipe(res);
}

async function handleApi(
  req,
  res,
  url,
  upstreamOrigin = 'https://www.douyin.com',
  stripLength = 0,
) {
  const body = req.method === 'GET' || req.method === 'HEAD' ? undefined : await readBody(req);
  const userCookie = req.headers['x-douyin-cookie'] || '';
  const token = await ensureTtwid();
  const msToken = url.searchParams.get('msToken') || '';
  const cookies = [];
  if (userCookie) cookies.push(userCookie);
  if (!userCookie.includes('ttwid=')) cookies.push(`ttwid=${token}`);
  if (msToken && !userCookie.includes('msToken=')) cookies.push(`msToken=${msToken}`);
  // 搜索/写接口的验证码指纹要与客户端的 verifyFp 参数一致，缺失时补齐。
  if (!userCookie.includes('s_v_web_id=')) {
    const fp = url.searchParams.get('verifyFp') || url.searchParams.get('fp') || '';
    if (fp) cookies.push(`s_v_web_id=${fp}`);
  }

  // 转发安全 SDK / 会话指纹相关请求头，漏掉会被抖音风控拦截。
  const forwarded = {};
  for (const [name, value] of Object.entries(req.headers)) {
    const lower = name.toLowerCase();
    if (
      lower === 'x-tt-session-dtrait' ||
      lower === 'uifid' ||
      lower === 'x-secsdk-csrf-token' ||
      lower === 'x-secsdk-csrf-request' ||
      lower === 'x-secsdk-csrf-version' ||
      lower.startsWith('bd-ticket-guard-')
    ) {
      if (value) forwarded[lower] = Array.isArray(value) ? value.join(', ') : value;
    }
  }

  const referer =
    req.headers['x-douyin-referer'] || 'https://www.douyin.com/?recommend=1';
  const headers = {
    'User-Agent': UA,
    Referer: referer,
    Origin: 'https://www.douyin.com',
    Accept: 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9',
    'Accept-Encoding': 'identity',
    'x-tt-argus': '1',
    'sec-fetch-site': 'same-origin',
    'sec-fetch-mode': 'cors',
    'sec-fetch-dest': 'empty',
    'sec-ch-ua-platform': '"Windows"',
    'sec-ch-ua-mobile': '?0',
    'sec-ch-ua': '"Not/A)Brand";v="8", "Chromium";v="130", "Google Chrome";v="130"',
    Cookie: cookies.join('; '),
    ...forwarded,
  };
  if (body !== undefined) {
    headers['Content-Type'] = req.headers['content-type'] || 'application/x-www-form-urlencoded';
  }
  const upstream = await fetch(`${upstreamOrigin}${req.url.slice(stripLength)}`, {
    method: req.method,
    headers,
    body,
    redirect: 'follow',
    signal: AbortSignal.timeout(30000),
  });
  const buffer = Buffer.from(await upstream.arrayBuffer());
  cors(res);
  const issuedToken = upstream.headers.get('x-ms-token');
  if (issuedToken) res.setHeader('x-ms-token', issuedToken);
  for (const name of [
    'x-tt-verify-passport-decision',
    'x-vc-bdturing-parameters',
    'x-ware-csrf-token',
    'bd-ticket-guard-server-data',
  ]) {
    const value = upstream.headers.get(name);
    if (value) res.setHeader(name, value);
  }
  res.writeHead(upstream.status, {
    'content-type': upstream.headers.get('content-type') || 'application/json',
    'cache-control': 'no-store',
  });
  res.end(buffer);
}

function collectUpstreamCookies(upstream) {
  const lines =
    typeof upstream.headers.getSetCookie === 'function'
      ? upstream.headers.getSetCookie()
      : [upstream.headers.get('set-cookie') || ''];
  const map = {};
  for (const line of lines) {
    for (const part of String(line).split(/,(?=\s*[A-Za-z0-9_-]+=)/)) {
      const match = part.match(/^\s*([A-Za-z0-9_-]+)=([^;]*)/);
      if (match && match[1] && match[2]) map[match[1]] = match[2];
    }
  }
  return map;
}

// 转发 passport / 私信 / 直播等跨域接口，并把上游 Set-Cookie 回传给 Flutter Web。
async function handleCrossDomain(req, res, targetBase, stripLength) {
  const body =
    req.method === 'GET' || req.method === 'HEAD' ? undefined : await readBody(req);
  let userCookie = req.headers['x-douyin-cookie'] || '';
  if (!userCookie.includes('ttwid=')) {
    try {
      const token = await ensureTtwid();
      userCookie = userCookie ? `${userCookie}; ttwid=${token}` : `ttwid=${token}`;
    } catch {
      // 直播与 passport 也允许在无 ttwid 时尝试，失败由上游返回。
    }
  }
  const pathAndQuery = req.url.slice(stripLength) || '/';
  const forwarded = {};
  for (const [name, value] of Object.entries(req.headers)) {
    const lower = name.toLowerCase();
    if (
      lower.startsWith('x-tt-') ||
      lower === 'web-sdk-version' ||
      lower === 'x-secsdk-csrf-token' ||
      lower === 'content-type'
    ) {
      forwarded[name] = value;
    }
  }
  const upstream = await fetch(`${targetBase}${pathAndQuery}`, {
    method: req.method,
    headers: {
      'User-Agent': UA,
      'Accept-Language': 'zh-CN,zh;q=0.9',
      'Accept-Encoding': 'identity',
      Origin: 'https://www.douyin.com',
      Referer: 'https://www.douyin.com/',
      ...forwarded,
      ...(userCookie ? { Cookie: userCookie } : {}),
    },
    body,
    redirect: 'manual',
    signal: AbortSignal.timeout(30000),
  });
  const cookies = collectUpstreamCookies(upstream);
  cors(res);
  res.setHeader(
    'x-douyin-cookies',
    Buffer.from(JSON.stringify(cookies), 'utf8').toString('base64'),
  );
  const headers = {
    'content-type':
      upstream.headers.get('content-type') || 'application/json; charset=utf-8',
    'cache-control': 'no-store',
    'accept-ranges': upstream.headers.get('accept-ranges') || 'bytes',
  };
  const location = upstream.headers.get('location');
  if (location) headers.location = location;
  const length = upstream.headers.get('content-length');
  if (length) headers['content-length'] = length;
  res.writeHead(upstream.status, headers);
  if (req.method === 'HEAD' || !upstream.body) {
    res.end();
    return;
  }
  Readable.fromWeb(upstream.body).pipe(res);
}

function serveStatic(req, res, url) {
  let pathname;
  try {
    pathname = decodeURIComponent(url.pathname);
  } catch {
    res.writeHead(400).end('Bad Request');
    return;
  }
  if (pathname === '/' || pathname === '') pathname = '/index.html';
  // 预览环境禁用 Flutter Service Worker 的离线缓存：
  // 接管后清空旧缓存并直接走网络，避免刷新后仍是旧构建。
  if (pathname === '/flutter_service_worker.js') {
    const body = `self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.map((key) => caches.delete(key)));
    await self.clients.claim();
  })());
});
`;
    res.writeHead(200, {
      'content-type': 'text/javascript; charset=utf-8',
      'content-length': Buffer.byteLength(body),
      'cache-control': 'no-store',
    });
    res.end(body);
    return;
  }
  const filePath = path.resolve(ROOT, `.${pathname}`);
  if (filePath !== ROOT && !filePath.startsWith(`${ROOT}${path.sep}`)) {
    res.writeHead(403).end('Forbidden');
    return;
  }
  fs.stat(filePath, (error, stats) => {
    if (error || !stats.isFile()) {
      if (path.extname(pathname)) {
        res.writeHead(404).end('Not Found');
      } else {
        serveFile(path.join(ROOT, 'index.html'), req, res);
      }
      return;
    }
    serveFile(filePath, req, res);
  });
}

function serveFile(filePath, req, res) {
  fs.stat(filePath, (error, stats) => {
    if (error || !stats.isFile()) {
      res.writeHead(404).end('Not Found');
      return;
    }
    const ext = path.extname(filePath).toLowerCase();
    const headers = {
      'content-type': MIME[ext] || 'application/octet-stream',
      'content-length': stats.size,
      'cache-control': ['.html', '.js', '.json'].includes(ext)
        ? 'no-store'
        : ext === '.wasm'
          ? 'public, max-age=86400'
          : 'public, max-age=3600',
    };
    res.writeHead(200, headers);
    if (req.method === 'HEAD') {
      res.end();
      return;
    }
    fs.createReadStream(filePath).on('error', () => res.destroy()).pipe(res);
  });
}

async function handle(req, res) {
  if (req.method === 'OPTIONS') {
    cors(res);
    res.writeHead(204).end();
    return;
  }
  const url = new URL(req.url, `http://${HOST}:${PORT}`);
  try {
    if (url.pathname === '/ttwid/union/register/') {
      await handleTtwid(res);
      return;
    }
    if (url.pathname === '/webid') {
      await handleWebid(req, res, url);
      return;
    }
    if (url.pathname === '/resolve') {
      await handleResolve(req, res, url);
      return;
    }
    if (url.pathname === '/media') {
      await handleMedia(req, res, url);
      return;
    }
    if (url.pathname.startsWith('/hj/')) {
      // 写入接口在独立写入域 www-hj.douyin.com 上执行。
      await handleApi(req, res, url, 'https://www-hj.douyin.com', '/hj'.length);
      return;
    }
    if (url.pathname.startsWith('/aweme/') || url.pathname.startsWith('/service/')) {
      await handleApi(req, res, url);
      return;
    }
    if (url.pathname.startsWith('/imapi/')) {
      await handleCrossDomain(req, res, 'https://imapi.douyin.com', '/imapi'.length);
      return;
    }
    if (url.pathname.startsWith('/live/')) {
      await handleCrossDomain(req, res, 'https://live.douyin.com', '/live'.length);
      return;
    }
    if (url.pathname.startsWith('/passport/')) {
      await handleCrossDomain(req, res, 'https://www.douyin.com', 0);
      return;
    }
    serveStatic(req, res, url);
  } catch (error) {
    if (
      url.pathname.startsWith('/hj/') ||
      url.pathname.startsWith('/aweme/') ||
      url.pathname.startsWith('/service/') ||
      url.pathname.startsWith('/imapi/') ||
      url.pathname.startsWith('/live/') ||
      url.pathname.startsWith('/passport/') ||
      url.pathname === '/resolve'
    ) {
      json(res, 502, { error: `proxy error: ${error.message}` });
    } else {
      cors(res);
      res.writeHead(502, { 'content-type': 'text/plain; charset=utf-8' });
      res.end(`proxy error: ${error.message}`);
    }
  }
}

if (!fs.existsSync(path.join(ROOT, 'index.html'))) {
  console.error('未找到 build/web/index.html，请先运行：flutter build web');
  process.exit(1);
}

http
  .createServer(handle)
  .listen(PORT, HOST, () => {
    console.log(`抖抖 Web 预览：http://127.0.0.1:${PORT}`);
    if (HOST === '0.0.0.0' || HOST === '::') {
      for (const list of Object.values(os.networkInterfaces())) {
        for (const item of list || []) {
          if (item.family === 'IPv4' && !item.internal) {
            console.log(`局域网访问：http://${item.address}:${PORT}`);
          }
        }
      }
    } else {
      console.log(`监听地址：http://${HOST}:${PORT}`);
    }
    console.log('同源代理已启用：/aweme、/hj、/ttwid、/webid、/resolve、/media');
  });
