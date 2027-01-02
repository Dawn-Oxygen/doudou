'use strict';

// 通过 CDP（Chrome DevTools Protocol）驱动本机 Edge / Chrome 中的一个真实抖音页面。
// 写请求与风控读回退都在该页面上下文里用原生 fetch 发出，由抖音官方安全 SDK
// （bdms / secsdk / ucSecureConsumerSDK / DTraitSDK）补齐 a_bogus、msToken、
// bd-ticket-guard-*、x-tt-session-dtrait 与 CSRF，不在页面外伪造这些头。
// 全程只使用 Node 内置模块（Node 22+ 自带全局 fetch 与 WebSocket）。

const fs = require('node:fs');
const path = require('node:path');
const { spawn, execFileSync } = require('node:child_process');

const WRITE_COOKIE_NAMES = new Set([
  'sessionid',
  'sessionid_ss',
  'sid_tt',
  'sid_guard',
  'uid_tt',
  'uid_tt_ss',
  'passport_csrf_token',
  'passport_csrf_token_default',
]);

// 账号绑定最强的会话键：客户端有登录态时，这些键在浏览器里必须与客户端一致，
// 客户端没有的值（如 minimal cookie 未带 sid_guard）也要清掉浏览器旧值，避免混用两个账号。
const SESSION_IDENTITY_COOKIE_NAMES = new Set([
  'sessionid',
  'sessionid_ss',
  'sid_tt',
  'sid_guard',
  'uid_tt',
  'uid_tt_ss',
]);

const SIGN_BASE_PARAMS =
  'device_platform=webapp&aid=6383&channel=channel_pc_web&pc_client_type=1' +
  '&version_code=170400&version_name=17.4.0';

// 与 App 直连请求相同的 Chrome/130 Windows 身份：页面桥写入若与读取的 UA/指纹不一致，
// 抖音会把同一会话当成两台设备并踢下线。
const CLIENT_UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';
const CLIENT_UA_METADATA = {
  brands: [
    { brand: 'Not/A)Brand', version: '8' },
    { brand: 'Chromium', version: '130' },
    { brand: 'Google Chrome', version: '130' },
  ],
  fullVersionList: [
    { brand: 'Not/A)Brand', version: '8.0.0.0' },
    { brand: 'Chromium', version: '130.0.0.0' },
    { brand: 'Google Chrome', version: '130.0.0.0' },
  ],
  fullVersion: '130.0.0.0',
  platform: 'Windows',
  platformVersion: '10.0.0',
  architecture: 'x86',
  model: '',
  mobile: false,
  bitness: '64',
  wow64: false,
};

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function findBrowserExecutable() {
  const candidates = [];
  if (process.env.DOUDOU_BROWSER) candidates.push(process.env.DOUDOU_BROWSER);
  const pf = process.env['ProgramFiles'] || 'C:\\Program Files';
  const pf86 = process.env['ProgramFiles(x86)'] || 'C:\\Program Files (x86)';
  const localAppData = process.env.LOCALAPPDATA || '';
  candidates.push(
    path.join(pf86, 'Microsoft/Edge/Application/msedge.exe'),
    path.join(pf, 'Microsoft/Edge/Application/msedge.exe'),
    path.join(pf, 'Google/Chrome/Application/chrome.exe'),
    path.join(pf86, 'Google/Chrome/Application/chrome.exe'),
    path.join(localAppData, 'Google/Chrome/Application/chrome.exe'),
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
    '/usr/bin/microsoft-edge',
  );
  for (const candidate of candidates) {
    if (candidate && fs.existsSync(candidate)) return candidate;
  }
  for (const name of ['google-chrome', 'chromium', 'microsoft-edge', 'msedge']) {
    try {
      const found = execFileSync('which', [name], {
        encoding: 'utf8',
        stdio: ['ignore', 'pipe', 'ignore'],
      }).trim();
      if (found) return found;
    } catch (_) {
      // 继续找下一个候选。
    }
  }
  return '';
}

async function fetchJson(url, timeoutMs = 2500, method = 'GET') {
  const response = await fetch(url, {
    method,
    signal: AbortSignal.timeout(timeoutMs),
  });
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  return response.json();
}

async function closeBrowserGracefully(port, timeoutMs = 3000) {
  const ver = await fetchJson(`http://127.0.0.1:${port}/json/version`, 1500);
  if (!ver.webSocketDebuggerUrl) return false;
  return new Promise((resolve) => {
    let settled = false;
    const ws = new WebSocket(ver.webSocketDebuggerUrl);
    const finish = (ok) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      try {
        ws.close();
      } catch (_) {}
      resolve(ok);
    };
    const timer = setTimeout(() => finish(false), timeoutMs);
    ws.addEventListener('open', () => {
      ws.send(JSON.stringify({ id: 1, method: 'Browser.close' }));
    });
    ws.addEventListener('close', () => finish(true));
    ws.addEventListener('error', () => finish(false));
  });
}

class CdpClient {
  constructor(wsUrl) {
    this.wsUrl = wsUrl;
    this.ws = null;
    this.nextId = 1;
    this.pending = new Map();
    this.connecting = null;
  }

  async connect() {
    if (this.ws && this.ws.readyState === WebSocket.OPEN) return;
    if (this.connecting) return this.connecting;
    this.connecting = new Promise((resolve, reject) => {
      const ws = new WebSocket(this.wsUrl);
      const timer = setTimeout(() => {
        try {
          ws.close();
        } catch (_) {}
        reject(new Error('CDP WebSocket 连接超时'));
      }, 8000);
      ws.addEventListener('open', () => {
        clearTimeout(timer);
        this.ws = ws;
        this.connecting = null;
        resolve();
      });
      ws.addEventListener('message', (event) => {
        let msg;
        try {
          msg = JSON.parse(typeof event.data === 'string' ? event.data : '');
        } catch (_) {
          return;
        }
        if (!msg.id) return;
        const entry = this.pending.get(msg.id);
        if (!entry) return;
        this.pending.delete(msg.id);
        clearTimeout(entry.timer);
        if (msg.error) {
          entry.reject(new Error(`${msg.error.message || 'CDP error'}`));
        } else {
          entry.resolve(msg.result || {});
        }
      });
      const onClose = () => {
        clearTimeout(timer);
        this.connecting = null;
        for (const [id, entry] of this.pending) {
          clearTimeout(entry.timer);
          entry.reject(new Error('CDP WebSocket 已断开'));
          this.pending.delete(id);
        }
        if (this.ws === ws) this.ws = null;
      };
      ws.addEventListener('close', onClose);
      ws.addEventListener('error', () => {
        clearTimeout(timer);
        if (this.ws !== ws) {
          this.connecting = null;
          reject(new Error('CDP WebSocket 连接失败'));
        }
      });
    });
    return this.connecting;
  }

  async send(method, params = {}, timeoutMs = 35000) {
    await this.connect();
    const id = this.nextId++;
    const payload = JSON.stringify({ id, method, params });
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`CDP ${method} 超时`));
      }, timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      try {
        this.ws.send(payload);
      } catch (error) {
        clearTimeout(timer);
        this.pending.delete(id);
        reject(error);
      }
    });
  }

  async evaluate(expression, timeoutMs = 35000) {
    const result = await this.send(
      'Runtime.evaluate',
      {
        expression,
        awaitPromise: true,
        returnByValue: true,
        timeout: timeoutMs - 2000,
      },
      timeoutMs,
    );
    if (result.exceptionDetails) {
      const text =
        result.exceptionDetails.exception?.description ||
        result.exceptionDetails.text ||
        '页面脚本执行失败';
      throw new Error(String(text).slice(0, 300));
    }
    return result.result ? result.result.value : undefined;
  }

  close() {
    for (const [, entry] of this.pending) {
      clearTimeout(entry.timer);
      entry.reject(new Error('CDP client closed'));
    }
    this.pending.clear();
    try {
      this.ws?.close();
    } catch (_) {}
    this.ws = null;
  }
}

class DouyinPageBridge {
  constructor(options = {}) {
    this.profileDir =
      options.profileDir ||
      process.env.DOUDOU_BROWSER_PROFILE ||
      path.resolve(__dirname, '..', '.tmp', 'douyin-browser-profile');
    this.browserPath = options.browserPath || findBrowserExecutable();
    this.child = null;
    this.ownsProcess = false;
    this.debugPort = 0;
    this.cdp = null;
    this.targetId = '';
    this.queue = Promise.resolve();
    this.lastClientSession = '';
    this.starting = null;
  }

  // 串行执行所有页面操作（等价 MyDouyin 的 writeGate），避免并发抢页面上下文。
  runExclusive(task) {
    const next = this.queue.then(task, task);
    this.queue = next.catch(() => {});
    return next;
  }

  async isReady() {
    if (!this.browserPath) return { available: false, ready: false, writeReady: false, signedIn: false };
    try {
      return await this.runExclusive(async () => {
        const info = await this.ensureStarted();
        await this._ensureDouyinTab();
        const state = await this._pageState();
        return {
          available: true,
          browser: path.basename(info.browserPath || this.browserPath),
          ready: state.readReady,
          writeReady: state.writeReady,
          signedIn: state.signedIn,
        };
      });
    } catch (error) {
      return {
        available: false,
        ready: false,
        writeReady: false,
        signedIn: false,
        error: String(error.message || error),
      };
    }
  }

  // 判断浏览器进程是否真实存活（DevToolsActivePort 文件在浏览器关闭后仍会残留，不能只看文件）。
  async _isBrowserAlive() {
    const candidates = [];
    if (this.debugPort) candidates.push(this.debugPort);
    const filePort = this._readExistingDebugPort();
    if (filePort && !candidates.includes(filePort)) candidates.push(filePort);
    for (const port of candidates) {
      try {
        await fetchJson(`http://127.0.0.1:${port}/json/version`, 1200);
        return true;
      } catch (_) {}
    }
    return false;
  }

  async status({ start = false } = {}) {
    return this.runExclusive(async () => {
      // start=false 是纯查询语义：只允许复用已在运行的浏览器，绝不允许顺带启动新窗口。
      if (!start && !(await this._isBrowserAlive())) {
        this._dropConnection();
        this.debugPort = 0;
        return {
          available: Boolean(this.browserPath),
          started: false,
          ready: false,
          writeReady: false,
          signedIn: false,
        };
      }
      try {
        const info = await this.ensureStarted();
        await this._ensureDouyinTab();
        await this._waitForDocument(10000);
        let readReady = false;
        let writeReady = false;
        try {
          const state = await this._pageState();
          readReady = state.readReady;
          writeReady = state.writeReady;
        } catch (_) {}
        const cookies = await this._exportCookies();
        return {
          available: true,
          started: true,
          browser: path.basename(info.browserPath || this.browserPath),
          ready: readReady,
          writeReady,
          signedIn: Boolean(cookies.sessionid || cookies.sessionid_ss),
          cookies,
        };
      } catch (error) {
        return {
          available: false,
          started: false,
          ready: false,
          writeReady: false,
          signedIn: false,
          error: String(error.message || error),
        };
      }
    });
  }

  _readExistingDebugPort() {
    try {
      const file = path.join(this.profileDir, 'DevToolsActivePort');
      if (!fs.existsSync(file)) return 0;
      const port = Number(fs.readFileSync(file, 'utf8').split(/\r?\n/)[0]);
      return Number.isInteger(port) && port > 0 ? port : 0;
    } catch (_) {
      return 0;
    }
  }

  async ensureStarted() {
    if (this.debugPort && this.cdp) {
      try {
        await fetchJson(`http://127.0.0.1:${this.debugPort}/json/version`, 2000);
        await this._ensureCdp();
        return { browserPath: this.browserPath };
      } catch (_) {
        this._dropConnection();
      }
    }
    if (this.starting) return this.starting;
    this.starting = this._startInternal().finally(() => {
      this.starting = null;
    });
    return this.starting;
  }

  async _startInternal() {
    if (!this.browserPath) {
      const error = new Error('未找到本机 Edge 或 Chrome，无法启用抖音页面签名');
      error.code = 'NO_BROWSER';
      throw error;
    }
    fs.mkdirSync(this.profileDir, { recursive: true });

    // 优先复用同一 profile 上仍在运行的浏览器（避免重复窗口）。
    let port = this._readExistingDebugPort();
    if (port) {
      try {
        await fetchJson(`http://127.0.0.1:${port}/json/version`, 1500);
      } catch (_) {
        port = 0;
      }
    }

    if (!port) {
      const child = spawn(
        this.browserPath,
        [
          '--remote-debugging-port=0',
          `--user-data-dir=${this.profileDir}`,
          '--no-first-run',
          '--no-default-browser-check',
          '--disable-blink-features=AutomationControlled',
          '--disable-features=TranslateUI',
          '--window-size=1280,860',
          'https://www.douyin.com/',
        ],
        { stdio: 'ignore', detached: false },
      );
      this.child = child;
      this.ownsProcess = true;
      child.on('exit', () => {
        if (this.child === child) {
          this.child = null;
          this.ownsProcess = false;
          this._dropConnection();
        }
      });

      const deadline = Date.now() + 25000;
      while (Date.now() < deadline) {
        const candidate = this._readExistingDebugPort();
        if (candidate) {
          try {
            await fetchJson(
              `http://127.0.0.1:${candidate}/json/version`,
              1200,
            );
            port = candidate;
            break;
          } catch (_) {
            // DevTools 端口尚未监听，继续等待。
          }
        }
        await sleep(300);
      }
      if (!port) {
        const error = new Error('抖音浏览器启动超时，请关闭残留窗口后重试');
        error.code = 'BROWSER_START_FAILED';
        throw error;
      }
    }

    this.debugPort = port;
    await this._ensureCdp();
    return { browserPath: this.browserPath, port };
  }

  _dropConnection() {
    if (this.cdp) {
      this.cdp.close();
      this.cdp = null;
    }
    this.targetId = '';
  }

  async _ensureCdp() {
    if (this.cdp && this.cdp.ws && this.cdp.ws.readyState === WebSocket.OPEN) {
      return;
    }
    const list = await fetchJson(
      `http://127.0.0.1:${this.debugPort}/json/list`,
      4000,
    );
    let target = (list || []).find(
      (t) => t.type === 'page' && String(t.url || '').startsWith('https://www.douyin.com'),
    );
    if (!target) {
      const pages = (list || []).filter((t) => t.type === 'page');
      target = pages[0];
    }
    if (!target) {
      target = await fetchJson(
        `http://127.0.0.1:${this.debugPort}/json/new?${encodeURIComponent('https://www.douyin.com/')}`,
        5000,
        'PUT',
      );
    }
    if (!target || !target.webSocketDebuggerUrl) {
      throw new Error('无法连接抖音页面调试目标');
    }
    this.targetId = target.id || '';
    this.cdp = new CdpClient(target.webSocketDebuggerUrl);
    await this.cdp.connect();
    await this.cdp.send('Page.enable');
    // 不开启 Runtime.enable：桥只用 Runtime.evaluate 命令、不订阅事件，
    // 少启用一个调试代理域可降低被页面反自动化脚本察觉的面。
    await this.cdp.send('Network.enable');
    try {
      await this.cdp.send('Emulation.setUserAgentOverride', {
        userAgent: CLIENT_UA,
        acceptLanguage: 'zh-CN,zh;q=0.9',
        platform: 'Win32',
        userAgentMetadata: CLIENT_UA_METADATA,
      });
    } catch (_) {}
  }

  async _ensureDouyinTab() {
    await this._ensureCdp();
    let href = '';
    try {
      href = String(await this.cdp.evaluate('location.href', 5000) || '');
    } catch (_) {
      this._dropConnection();
      await this._ensureCdp();
      href = '';
    }
    // 只有 www.douyin.com 页面能同源签名写请求；从直播房间页回来时也要 Navigate 回来。
    const onDouyin = (() => {
      try {
        return new URL(href).hostname === 'www.douyin.com';
      } catch (_) {
        return false;
      }
    })();
    if (!onDouyin) {
      await this.cdp.send('Page.navigate', { url: 'https://www.douyin.com/' });
      await this._waitForDocument(12000);
    }
  }

  async _waitForDocument(timeoutMs) {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      try {
        const state = await this.cdp.evaluate('document.readyState', 5000);
        if (state === 'interactive' || state === 'complete') return;
      } catch (_) {
        // 导航中上下文暂时不可用。
      }
      await sleep(250);
    }
  }

  async _pageState() {
    const raw = await this.cdp.evaluate(`(() => {
      const sdk = window.ucSecureConsumerSDK;
      const status = sdk && typeof sdk.getStatus === 'function' ? sdk.getStatus() : null;
      return {
        complete: document.readyState === 'complete',
        active: document.readyState !== 'loading',
        bdms: !!window.bdms,
        dtrait: !!window.DTraitSDK,
        guardReady: !status || status.state === 'ready',
        cookie: document.cookie || '',
      };
    })()`);
    return {
      readReady: Boolean(raw && raw.active && raw.bdms),
      writeReady: Boolean(raw && raw.complete && raw.bdms && raw.dtrait && raw.guardReady),
      signedIn: /(?:^|;\s*)sessionid=[^;]+/.test(raw?.cookie || ''),
    };
  }

  async _readRawCookies() {
    const { cookies = [] } = await this.cdp.send('Network.getCookies', {
      urls: ['https://www.douyin.com/', 'https://www-hj.douyin.com/'],
    });
    return cookies;
  }

  async _exportCookies() {
    const list = await this._readRawCookies();
    const map = {};
    // host-only 的 www.douyin.com 后写，优先覆盖可能较旧的 .douyin.com 同名项。
    const sorted = [...list].sort((a, b) => {
      const aHost = a.domain === 'www.douyin.com' ? 1 : 0;
      const bHost = b.domain === 'www.douyin.com' ? 1 : 0;
      return aHost - bHost;
    });
    for (const ck of sorted) {
      const domain = String(ck.domain || '').replace(/^\./, '').toLowerCase();
      if (domain === 'www-hj.douyin.com' && WRITE_COOKIE_NAMES.has(ck.name)) {
        continue;
      }
      if (ck.name && ck.value) map[ck.name] = ck.value;
    }
    return map;
  }

  // 收敛 sessionid / sid_guard 等登录 Cookie 到唯一一份 .douyin.com，避免浏览器同时
  // 发送 host-only 与 domain 两份不同值的 sessionid 被判会话异常。
  async _unifyWriteCookies(baseMap) {
    const list = await this._readRawCookies();
    const chosen = {};
    for (const ck of list) {
      if (!WRITE_COOKIE_NAMES.has(ck.name) || !ck.value) continue;
      if (ck.domain === 'www.douyin.com') {
        chosen[ck.name] = ck.value;
      } else if (!(ck.name in chosen)) {
        chosen[ck.name] = ck.value;
      }
    }
    for (const [name, value] of Object.entries(chosen)) {
      for (const domain of ['www.douyin.com', 'www-hj.douyin.com']) {
        try {
          await this.cdp.send('Network.deleteCookies', { name, domain });
        } catch (_) {}
      }
      await this.cdp.send('Network.setCookie', {
        name,
        value: String(value),
        domain: '.douyin.com',
        path: '/',
        secure: true,
        httpOnly: name !== 'passport_csrf_token' && name !== 'passport_csrf_token_default',
      });
    }
    return { ...baseMap, ...chosen };
  }

  async _writeCookieSet(entries) {
    for (const { name, value, domain } of entries) {
      if (!name || !value) continue;
      await this.cdp.send('Network.setCookie', {
        name,
        value: String(value),
        domain,
        path: '/',
        secure: true,
        ...(name.startsWith('passport_csrf_') ? { httpOnly: false } : {}),
      });
    }
  }

  // 把客户端的 Cookie 完整同步进浏览器；清除同名旧 host-only Cookie 避免重复发送。
  async _pushClientCookies(cookieMap) {
    const entries = Object.entries(cookieMap || {}).filter(([k, v]) =>
      Boolean(k && v),
    );
    if (!entries.length) return;
    const existingHostOnly = new Set();
    try {
      const raw = await this._readRawCookies();
      for (const ck of raw) {
        if (
          ck.name &&
          (ck.domain === 'www.douyin.com' || ck.domain === 'www-hj.douyin.com')
        ) {
          existingHostOnly.add(`${ck.name}|${ck.domain}`);
        }
      }
    } catch (_) {}
    for (const [name] of entries) {
      for (const domain of ['www.douyin.com', 'www-hj.douyin.com']) {
        if (!existingHostOnly.has(`${name}|${domain}`)) continue;
        try {
          await this.cdp.send('Network.deleteCookies', { name, domain });
        } catch (_) {}
      }
    }
    const cookies = entries.map(([name, value]) => ({
      name,
      value: String(value),
      domain: '.douyin.com',
      path: '/',
      secure: true,
      httpOnly: false,
    }));
    try {
      await this.cdp.send('Network.setCookies', { cookies });
    } catch (_) {
      for (const cookie of cookies) {
        await this._writeCookieSet([
          { name: cookie.name, value: cookie.value, domain: cookie.domain },
        ]);
      }
    }
  }

  // 把客户端的登录会话键完整镜像到浏览器：有值的覆盖，无值的删除，
  // 避免 sessionid 来自 A、sid_guard 来自 B 的混合会话被抖音判定异常并踢下线。
  async _applyClientSession(clientCookies) {
    for (const name of WRITE_COOKIE_NAMES) {
      const value = String(clientCookies?.[name] || '');
      if (!value && !SESSION_IDENTITY_COOKIE_NAMES.has(name)) continue;
      for (const domain of ['www.douyin.com', 'www-hj.douyin.com', '.douyin.com']) {
        try {
          await this.cdp.send('Network.deleteCookies', { name, domain });
        } catch (_) {}
      }
      if (value) {
        await this._writeCookieSet([{ name, value, domain: '.douyin.com' }]);
      }
    }
  }

  // 写请求前后保持同一身份：客户端登录态存在时，先清掉浏览器残留会话，
  // 再把客户端的整份 Cookie（含 ttwid / odin_tt / UIFID / s_v_web_id / msToken）
  // 覆盖进浏览器，避免读请求与写请求被抖音识别成两台设备而踢下线。
  async _syncBefore(clientCookies) {
    await this._ensureDouyinTab();
    let browserMap = await this._exportCookies();
    const clientSession = clientCookies?.sessionid || clientCookies?.sessionid_ss || '';

    if (clientSession) {
      await this._applyClientSession(clientCookies);
      await this._pushClientCookies(clientCookies);
      browserMap = await this._exportCookies();
    } else {
      // 匿名会话只补浏览器尚未持有的键，保留浏览器自身续期的值。
      const missing = {};
      for (const [k, v] of Object.entries(clientCookies || {})) {
        if (v && !browserMap[k]) missing[k] = v;
      }
      if (Object.keys(missing).length) {
        await this._pushClientCookies(missing);
        browserMap = await this._exportCookies();
      }
    }

    browserMap = await this._unifyWriteCookies(browserMap);
    this.lastClientSession = clientSession || browserMap.sessionid || browserMap.sessionid_ss || '';
    return browserMap;
  }

  async _syncAfter(baseMap) {
    const latest = await this._exportCookies();
    const merged = await this._unifyWriteCookies({ ...baseMap, ...latest });
    this.lastClientSession = merged.sessionid || merged.sessionid_ss || this.lastClientSession;
    return merged;
  }

  // 在直播房间页发言：/webcast/room/chat/ 只接受同源房间页脚本签名，
  // 因此先把窗口导航到 live.douyin.com/{webRid}，等页面 bdms 就绪后发一次 XHR。
  // 对齐 MyDouyin internal/dy/live_comment.go（SendLiveComment）。
  async sendLiveComment({ webRid, roomId, content, cookies = {} }) {
    return this.runExclusive(async () => {
      const rid = String(webRid || '').trim();
      const room = String(roomId || '').trim();
      const text = String(content || '').trim();
      if (!rid || !/^\d+$/.test(rid) || !/^\d+$/.test(room) || room === '0') {
        return { ok: false, code: 'LIVE_ROOM_INVALID', message: '直播间信息还没准备好' };
      }
      if (!text || [...text].length > 50) {
        return { ok: false, code: 'LIVE_COMMENT_TEXT', message: '请输入 1 到 50 个字' };
      }
      const baseCookies = await this._syncBefore(cookies);
      const roomUrl = `https://live.douyin.com/${rid}`;
      const roomPath = `/${rid}`;
      let onRoom = false;
      try {
        const href = String(await this.cdp.evaluate('location.href', 5000) || '');
        const u = new URL(href);
        onRoom = u.origin === 'https://live.douyin.com' && u.pathname.replace(/\/+$/, '') === roomPath;
      } catch (_) {}
      if (!onRoom) {
        try {
          await this.cdp.send('Page.navigate', { url: roomUrl });
          await this._waitForDocument(15000);
        } catch (_) {
          // 导航中的上下文错误交给下面的就绪轮询兜底。
        }
      }

      // 等房间页可签名；期间持续静音页面视频，避免隐藏窗口外放直播声音。
      let ready = false;
      const deadline = Date.now() + 20000;
      while (Date.now() < deadline) {
        try {
          const state = await this.cdp.evaluate(`(() => {
  document.querySelectorAll('video,audio').forEach((m) => { m.muted = true; try { m.pause(); } catch (_) {} });
  return JSON.stringify({
    ready: location.origin === 'https://live.douyin.com' &&
      location.pathname.replace(/\\/+$/, '') === ${JSON.stringify(roomPath)} &&
      document.readyState !== 'loading' &&
      typeof window.bdms === 'object',
  });
})()`, 5000);
          if (JSON.parse(state || '{}').ready) {
            ready = true;
            break;
          }
        } catch (_) {
          // 页面还在导航。
        }
        await sleep(300);
      }
      if (!ready) {
        await this._leaveLiveRoom();
        return { ok: false, code: 'LIVE_PAGE_NOT_READY', message: '直播间页面还没准备好，请稍后再试' };
      }

      const args = JSON.stringify([rid, room, text]);
      const expression = `(async () => {
  const [webRID, roomID, text] = ${args};
  document.querySelectorAll('video,audio').forEach((m) => { m.muted = true; try { m.pause(); } catch (_) {} });
  const path = location.pathname.replace(/\\/+$/, '');
  if (location.origin !== 'https://live.douyin.com' || path !== '/' + webRID ||
      document.readyState === 'loading' || typeof window.bdms !== 'object') {
    return { error: '直播间还没准备好，请稍后再试' };
  }
  const url = new URL('/webcast/room/chat/', location.origin);
  url.search = new URLSearchParams({
    aid: '6383', app_name: 'douyin_web', live_id: '1', device_platform: 'web',
    language: navigator.language,
    enter_from: (window.__INVISIBLE_QUERY__ && window.__INVISIBLE_QUERY__.enter_from_merge) || '',
    cookie_enabled: navigator.cookieEnabled, screen_width: screen.width, screen_height: screen.height,
    browser_language: navigator.language, browser_platform: navigator.platform,
    room_id: roomID, content: text, type: '0',
  });
  return await new Promise((resolve) => {
    const req = new XMLHttpRequest();
    req.open('GET', url.href);
    req.withCredentials = true;
    req.timeout = 8000;
    req.setRequestHeader('Content-Type', 'application/json');
    req.onload = () => resolve({ http: req.status, body: req.responseText });
    req.onerror = req.ontimeout = req.onabort = () => resolve({});
    req.send();
  });
})()`;

      let reply = null;
      try {
        reply = await this.cdp.evaluate(expression, 20000);
      } catch (_) {
        reply = null;
      }
      const result = this._parseLiveCommentReply(reply, text);
      await this._leaveLiveRoom();
      const updated = await this._syncAfter(baseCookies);
      return { ...result, cookies: updated };
    });
  }

  async _leaveLiveRoom() {
    // 播报结束后把窗口放回 www.douyin.com，后续写请求才能同源签名。
    try {
      await this.cdp.send('Page.navigate', { url: 'https://www.douyin.com/' });
    } catch (_) {}
  }

  _parseLiveCommentReply(reply, text) {
    const unconfirmed = (detail) => {
      console.warn(`[page-bridge] live comment unconfirmed: ${detail}`);
      return {
        ok: false,
        code: 'LIVE_COMMENT_UNCONFIRMED',
        message: '没收到抖音的发送确认，请先查看互动栏再重试',
      };
    };
    if (!reply || typeof reply !== 'object') return unconfirmed('empty reply');
    if (reply.error) {
      return { ok: false, code: 'LIVE_PAGE_NOT_READY', message: String(reply.error) };
    }
    if (!reply.http) return unconfirmed('network error or timeout');
    let data;
    try {
      data = JSON.parse(reply.body || '');
    } catch (_) {
      return unconfirmed(`HTTP ${reply.http} non-JSON body`);
    }
    if (reply.http !== 200 || !data || typeof data !== 'object' || typeof data.status_code !== 'number') {
      return unconfirmed(`HTTP ${reply.http} status_code=${data && data.status_code}`);
    }
    if (data.status_code !== 0) {
      const info = data.data && typeof data.data === 'object' ? data.data : data;
      for (const field of ['prompts', 'toast']) {
        const reason = typeof info[field] === 'string' ? info[field].trim() : '';
        if (reason) {
          return {
            ok: false,
            code: `LIVE_COMMENT_${data.status_code}`,
            message: [...reason].slice(0, 100).join(''),
          };
        }
      }
      if (data.status_code === 50001) {
        return { ok: false, code: 'LIVE_COMMENT_MUTED', message: '你在这个直播间被禁言了' };
      }
      if (data.status_code === 50008) {
        return { ok: false, code: 'LIVE_COMMENT_TOO_LONG', message: '评论超出抖音的字数限制' };
      }
      return {
        ok: false,
        code: `LIVE_COMMENT_${data.status_code}`,
        message: `抖音未接受评论（${data.status_code}）`,
      };
    }
    const info = data.data && typeof data.data === 'object' ? data.data : {};
    const user = info.user && typeof info.user === 'object' ? info.user : {};
    return {
      ok: true,
      message: {
        id: info.msg_id_str != null ? String(info.msg_id_str) : '',
        nickname: typeof user.nickname === 'string' ? user.nickname : '',
        content: typeof info.content === 'string' && info.content ? info.content : text,
      },
    };
  }

  // 在直播房间页点赞：/webcast/room/like/ 需要房间页同源签名 + CSRF 头。
  // 与发言共用同一套流程：临时导航到房间页、等 bdms 就绪、发一次请求后回到主站。
  async sendLiveLike({ webRid, roomId, count = 1, cookies = {} }) {
    return this.runExclusive(async () => {
      const rid = String(webRid || '').trim();
      const room = String(roomId || '').trim();
      const n = Math.max(1, Math.min(50, Number.parseInt(count, 10) || 1));
      if (!rid || !/^\d+$/.test(rid) || !/^\d+$/.test(room) || room === '0') {
        return { ok: false, code: 'LIVE_ROOM_INVALID', message: '直播间信息还没准备好' };
      }
      const baseCookies = await this._syncBefore(cookies);
      const roomUrl = `https://live.douyin.com/${rid}`;
      const roomPath = `/${rid}`;
      let onRoom = false;
      try {
        const href = String(await this.cdp.evaluate('location.href', 5000) || '');
        const u = new URL(href);
        onRoom = u.origin === 'https://live.douyin.com' && u.pathname.replace(/\/+$/, '') === roomPath;
      } catch (_) {}
      if (!onRoom) {
        try {
          await this.cdp.send('Page.navigate', { url: roomUrl });
          await this._waitForDocument(15000);
        } catch (_) {}
      }
      let ready = false;
      const deadline = Date.now() + 20000;
      while (Date.now() < deadline) {
        try {
          const state = await this.cdp.evaluate(`(() => {
  document.querySelectorAll('video,audio').forEach((m) => { m.muted = true; try { m.pause(); } catch (_) {} });
  return JSON.stringify({
    ready: location.origin === 'https://live.douyin.com' &&
      location.pathname.replace(/\\/+$/, '') === ${JSON.stringify(roomPath)} &&
      document.readyState !== 'loading' &&
      typeof window.bdms === 'object',
  });
})()`, 5000);
          if (JSON.parse(state || '{}').ready) {
            ready = true;
            break;
          }
        } catch (_) {}
        await sleep(300);
      }
      if (!ready) {
        await this._leaveLiveRoom();
        return { ok: false, code: 'LIVE_PAGE_NOT_READY', message: '直播间页面还没准备好，请稍后再试' };
      }
      const args = JSON.stringify([rid, room, n]);
      const expression = `(async () => {
  const [webRID, roomID, likeCount] = ${args};
  document.querySelectorAll('video,audio').forEach((m) => { m.muted = true; try { m.pause(); } catch (_) {} });
  const path = location.pathname.replace(/\\/+$/, '');
  if (location.origin !== 'https://live.douyin.com' || path !== '/' + webRID ||
      document.readyState === 'loading' || typeof window.bdms !== 'object') {
    return { error: '直播间还没准备好，请稍后再试' };
  }
  const url = new URL('/webcast/room/like/', location.origin);
  url.search = new URLSearchParams({
    aid: '6383', app_name: 'douyin_web', live_id: '1', device_platform: 'web',
    language: navigator.language, enter_from: 'web_live',
    cookie_enabled: navigator.cookieEnabled, screen_width: screen.width, screen_height: screen.height,
    browser_language: navigator.language, browser_platform: navigator.platform,
    browser_name: 'Mozilla', browser_version: navigator.appVersion || '',
    room_id: roomID, count: String(likeCount),
  });
  const csrf = await new Promise((resolve) => {
    try {
      const head = new XMLHttpRequest();
      head.open('HEAD', url.href);
      head.withCredentials = true;
      head.timeout = 5000;
      head.setRequestHeader('x-secsdk-csrf-request', '1');
      head.setRequestHeader('x-secsdk-csrf-version', '1.2.22');
      head.onload = () => {
        const raw = head.getResponseHeader('x-ware-csrf-token') || '';
        const parts = raw.split(',');
        resolve(parts.length > 1 ? parts[1].trim() : '');
      };
      head.onerror = head.ontimeout = head.onabort = () => resolve('');
      head.send();
    } catch (_) {
      resolve('');
    }
  });
  return await new Promise((resolve) => {
    const req = new XMLHttpRequest();
    req.open('POST', url.href);
    req.withCredentials = true;
    req.timeout = 8000;
    req.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded');
    if (csrf) req.setRequestHeader('x-secsdk-csrf-token', csrf);
    req.onload = () => resolve({ http: req.status, body: req.responseText });
    req.onerror = req.ontimeout = req.onabort = () => resolve({});
    req.send('');
  });
})()`;
      let reply = null;
      try {
        reply = await this.cdp.evaluate(expression, 20000);
      } catch (_) {
        reply = null;
      }
      const result = this._parseLiveLikeReply(reply);
      await this._leaveLiveRoom();
      const updated = await this._syncAfter(baseCookies);
      return { ...result, cookies: updated };
    });
  }

  _parseLiveLikeReply(reply) {
    const unconfirmed = (detail) => {
      console.warn(`[page-bridge] live like unconfirmed: ${detail}`);
      return {
        ok: false,
        code: 'LIVE_LIKE_UNCONFIRMED',
        message: '没收到抖音的点赞确认，请稍后重试',
      };
    };
    if (!reply || typeof reply !== 'object') return unconfirmed('empty reply');
    if (reply.error) {
      return { ok: false, code: 'LIVE_PAGE_NOT_READY', message: String(reply.error) };
    }
    if (!reply.http) return unconfirmed('network error or timeout');
    let data;
    try {
      data = JSON.parse(reply.body || '');
    } catch (_) {
      return unconfirmed(`HTTP ${reply.http} non-JSON body`);
    }
    if (reply.http !== 200 || !data || typeof data !== 'object' || typeof data.status_code !== 'number') {
      return unconfirmed(`HTTP ${reply.http} status_code=${data && data.status_code}`);
    }
    if (data.status_code !== 0) {
      const info = data.data && typeof data.data === 'object' ? data.data : data;
      for (const field of ['prompts', 'toast']) {
        const reason = typeof info[field] === 'string' ? info[field].trim() : '';
        if (reason) {
          return {
            ok: false,
            code: `LIVE_LIKE_${data.status_code}`,
            message: [...reason].slice(0, 100).join(''),
          };
        }
      }
      return {
        ok: false,
        code: `LIVE_LIKE_${data.status_code}`,
        message: `抖音未接受点赞（${data.status_code}）`,
      };
    }
    return { ok: true };
  }

  // 在直播房间页送礼：/webcast/room/send_gift/ 需要房间页同源签名 + CSRF 头。
  // 与点赞共用同一套流程；涉及真实抖币消费，调用方必须先完成强确认。
  async sendLiveGift({ webRid, roomId, giftId, giftCount = 1, cookies = {} }) {
    return this.runExclusive(async () => {
      const rid = String(webRid || '').trim();
      const room = String(roomId || '').trim();
      const gift = String(giftId || '').trim();
      const n = Math.max(1, Math.min(999, Number.parseInt(giftCount, 10) || 1));
      if (!rid || !/^\d+$/.test(rid) || !/^\d+$/.test(room) || room === '0') {
        return { ok: false, code: 'LIVE_ROOM_INVALID', message: '直播间信息还没准备好' };
      }
      if (!gift || !/^\d+$/.test(gift)) {
        return { ok: false, code: 'LIVE_GIFT_INVALID', message: '礼物信息无效，请重新选择礼物' };
      }
      const baseCookies = await this._syncBefore(cookies);
      const roomUrl = `https://live.douyin.com/${rid}`;
      const roomPath = `/${rid}`;
      let onRoom = false;
      try {
        const href = String(await this.cdp.evaluate('location.href', 5000) || '');
        const u = new URL(href);
        onRoom = u.origin === 'https://live.douyin.com' && u.pathname.replace(/\/+$/, '') === roomPath;
      } catch (_) {}
      if (!onRoom) {
        try {
          await this.cdp.send('Page.navigate', { url: roomUrl });
          await this._waitForDocument(15000);
        } catch (_) {}
      }
      let ready = false;
      const deadline = Date.now() + 20000;
      while (Date.now() < deadline) {
        try {
          const state = await this.cdp.evaluate(`(() => {
  document.querySelectorAll('video,audio').forEach((m) => { m.muted = true; try { m.pause(); } catch (_) {} });
  return JSON.stringify({
    ready: location.origin === 'https://live.douyin.com' &&
      location.pathname.replace(/\\/+$/, '') === ${JSON.stringify(roomPath)} &&
      document.readyState !== 'loading' &&
      typeof window.bdms === 'object',
  });
})()`, 5000);
          if (JSON.parse(state || '{}').ready) {
            ready = true;
            break;
          }
        } catch (_) {}
        await sleep(300);
      }
      if (!ready) {
        await this._leaveLiveRoom();
        return { ok: false, code: 'LIVE_PAGE_NOT_READY', message: '直播间页面还没准备好，请稍后再试' };
      }
      const args = JSON.stringify([rid, room, gift, n]);
      const expression = `(async () => {
  const [webRID, roomID, giftID, giftCnt] = ${args};
  document.querySelectorAll('video,audio').forEach((m) => { m.muted = true; try { m.pause(); } catch (_) {} });
  const path = location.pathname.replace(/\\/+$/, '');
  if (location.origin !== 'https://live.douyin.com' || path !== '/' + webRID ||
      document.readyState === 'loading' || typeof window.bdms !== 'object') {
    return { error: '直播间还没准备好，请稍后再试' };
  }
  const url = new URL('/webcast/room/send_gift/', location.origin);
  url.search = new URLSearchParams({
    aid: '6383', app_name: 'douyin_web', live_id: '1', device_platform: 'web',
    language: navigator.language, enter_from: 'web_live',
    cookie_enabled: navigator.cookieEnabled, screen_width: screen.width, screen_height: screen.height,
    browser_language: navigator.language, browser_platform: navigator.platform,
    browser_name: 'Mozilla', browser_version: navigator.appVersion || '',
    room_id: roomID,
  });
  const csrf = await new Promise((resolve) => {
    try {
      const head = new XMLHttpRequest();
      head.open('HEAD', url.href);
      head.withCredentials = true;
      head.timeout = 5000;
      head.setRequestHeader('x-secsdk-csrf-request', '1');
      head.setRequestHeader('x-secsdk-csrf-version', '1.2.22');
      head.onload = () => {
        const raw = head.getResponseHeader('x-ware-csrf-token') || '';
        const parts = raw.split(',');
        resolve(parts.length > 1 ? parts[1].trim() : '');
      };
      head.onerror = head.ontimeout = head.onabort = () => resolve('');
      head.send();
    } catch (_) {
      resolve('');
    }
  });
  return await new Promise((resolve) => {
    const req = new XMLHttpRequest();
    req.open('POST', url.href);
    req.withCredentials = true;
    req.timeout = 10000;
    req.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded');
    if (csrf) req.setRequestHeader('x-secsdk-csrf-token', csrf);
    req.onload = () => resolve({ http: req.status, body: req.responseText });
    req.onerror = req.ontimeout = req.onabort = () => resolve({});
    const form = new URLSearchParams({
      room_id: roomID,
      gift_id: giftID,
      gift_count: String(giftCnt),
      gift_action: '1',
      panel_type: '1',
    });
    req.send(form.toString());
  });
})()`;
      let reply = null;
      try {
        reply = await this.cdp.evaluate(expression, 22000);
      } catch (_) {
        reply = null;
      }
      const result = this._parseLiveGiftReply(reply);
      await this._leaveLiveRoom();
      const updated = await this._syncAfter(baseCookies);
      return { ...result, cookies: updated };
    });
  }

  _parseLiveGiftReply(reply) {
    const unconfirmed = (detail) => {
      console.warn(`[page-bridge] live gift unconfirmed: ${detail}`);
      return {
        ok: false,
        code: 'LIVE_GIFT_UNCONFIRMED',
        message: '没收到抖音的送礼确认，请勿重复提交，避免重复消费',
      };
    };
    if (!reply || typeof reply !== 'object') return unconfirmed('empty reply');
    if (reply.error) {
      return { ok: false, code: 'LIVE_PAGE_NOT_READY', message: String(reply.error) };
    }
    if (!reply.http) return unconfirmed('network error or timeout');
    let data;
    try {
      data = JSON.parse(reply.body || '');
    } catch (_) {
      return unconfirmed(`HTTP ${reply.http} non-JSON body`);
    }
    if (reply.http !== 200 || !data || typeof data !== 'object' || typeof data.status_code !== 'number') {
      return unconfirmed(`HTTP ${reply.http} status_code=${data && data.status_code}`);
    }
    if (data.status_code !== 0) {
      const info = data.data && typeof data.data === 'object' ? data.data : data;
      for (const field of ['prompts', 'toast', 'error']) {
        const reason = typeof info[field] === 'string' ? info[field].trim() : '';
        if (reason) {
          return {
            ok: false,
            code: `LIVE_GIFT_${data.status_code}`,
            message: [...reason].slice(0, 100).join(''),
          };
        }
      }
      return {
        ok: false,
        code: `LIVE_GIFT_${data.status_code}`,
        message: `抖音未接受送礼（${data.status_code}）`,
      };
    }
    return { ok: true };
  }

  // 在页面里执行一次官方 fetch，并由抖音自己的脚本完成签名与安全头注入。
  async fetchInPage(options) {
    return this.runExclusive(async () => {
      await this.ensureStarted();
      const baseCookies = await this._syncBefore(options.cookies || {});
      const isWrite = Boolean(options.write);
      const method = options.method || (isWrite ? 'POST' : 'GET');
      let targetUrl;
      try {
        const u = new URL(options.url);
        if (u.hostname !== 'douyin.com' && !u.hostname.endsWith('.douyin.com')) {
          throw new Error('invalid host');
        }
        targetUrl = u.toString();
      } catch (_) {
        throw new Error('页面桥只接受抖音域名地址');
      }

      const args = {
        url: targetUrl,
        method,
        body: options.body || '',
        contentType: options.contentType || 'application/x-www-form-urlencoded; charset=UTF-8',
        csrfDowngrade: Boolean(options.csrfDowngrade),
        write: isWrite,
      };
      const expression = `(async () => {
  const opts = ${JSON.stringify(args)};
  const sleep = (ms) => new Promise(r => setTimeout(r, ms));
  const isWrite = ${isWrite ? 'true' : 'false'};
  const signingReady = await (async () => {
    for (const start = Date.now(); ;) {
      if (isWrite) {
        // 写请求（MyDouyin #1455）：必须等 bdms + DTraitSDK + ucSecureConsumerSDK ready，
        // 确保官方 SDK 补齐 bd-ticket-guard 与 x-tt-session-dtrait，缺头宁可不发。
        const sdk = window.ucSecureConsumerSDK;
        const status = sdk && typeof sdk.getStatus === 'function' && sdk.getStatus();
        if (document.readyState === 'complete' && window.bdms && window.DTraitSDK && (!status || status.state === 'ready')) {
          if (!window.__doudouSigningSince) window.__doudouSigningSince = Date.now();
          if (Date.now() - window.__doudouSigningSince >= 500) return true;
        }
      } else if (document.readyState !== 'loading' && window.bdms) {
        // 读请求（MyDouyin pageGet / waitForPageJS）：只需 bdms 给 URL 补 a_bogus，
        // 访客首页 DTraitSDK 未加载属正常，不能因此拦截读请求。
        if (!window.__doudouReadSigningSince) window.__doudouReadSigningSince = Date.now();
        if (Date.now() - window.__doudouReadSigningSince >= 300) return true;
      }
      if (Date.now() - start >= (isWrite ? 10000 : 8000)) return false;
      await sleep(100);
    }
  })();
  if (!signingReady) return { http: 0, text: '', notReady: true };

  document.querySelectorAll('video,audio').forEach(m => { m.muted = true; try { m.pause(); } catch (_) {} });
  if (!window.__doudouPointerSeen) {
    window.__doudouPointerSeen = true;
    document.dispatchEvent(new MouseEvent('mousemove', { clientX: Math.round(innerWidth / 2), clientY: Math.round(innerHeight / 2), bubbles: true }));
    await sleep(300);
  }

  const capEl = document.getElementById('captcha_container');
  const capBefore = capEl ? capEl.childElementCount : 0;
  const hasCaptcha = () => {
    if (capEl && capEl.childElementCount > capBefore) return true;
    if (document.querySelector('.captcha_verify_container, .vc-captcha-verify-container, #secsdk-captcha-drag-wrapper, iframe[src*="/verifycenter/captcha/"], #vc_captcha_wrapper')) return true;
    return [...document.querySelectorAll('#uc-second-verify *, .second-verify-mask, [class*="second_verify_mask"], [class*="face_auth_mask"], .vc-second-valid-container, .vc-second-valid-mask')].some(el => {
      const r = el.getBoundingClientRect();
      return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility === 'visible';
    });
  };

  const headers = { 'content-type': opts.contentType };
  if (opts.csrfDowngrade) headers['x-secsdk-csrf-token'] = 'DOWNGRADE';
  const init = { method: opts.method, credentials: 'include', headers };
  if (opts.method !== 'GET' && opts.method !== 'HEAD') init.body = opts.body;

  return await new Promise((resolve) => {
    let done = false;
    const finish = (v) => {
      if (done) return;
      done = true;
      clearInterval(iv);
      clearTimeout(to);
      resolve(v);
    };
    const iv = setInterval(() => {
      if (hasCaptcha()) finish({ http: 200, text: '', verify: true });
    }, 200);
    const to = setTimeout(() => {
      finish({ http: 200, text: '', verify: true });
    }, 15000);
    fetch(opts.url, init).then(async (r) => {
      const text = await r.text();
      let code = null;
      try { code = JSON.parse(text).status_code; } catch (_) {}
      finish({
        http: r.status,
        code,
        text,
        verify: false,
        passport: r.headers.get('x-tt-verify-passport-decision') || '',
        bdturing: r.headers.get('x-vc-bdturing-parameters') || '',
        finalUrl: r.url || opts.url,
      });
    }).catch((e) => {
      finish({ http: 0, text: String((e && e.message) || e), networkError: true });
    });
  });
})()`;

      let reply;
      try {
        reply = await this.cdp.evaluate(expression, 45000);
      } catch (error) {
        // 页面可能在导航或上下文销毁：重连一次后再报给上层决定回退。
        this._dropConnection();
        await this._ensureCdp();
        throw error;
      }
      const cookies = await this._syncAfter(baseCookies);
      reply = reply || { http: 0, text: '', networkError: true };

      // 命中人机验证时把真实浏览器窗口带到前台，让用户就在签名会话所在的窗口过滑块。
      let passportFlow = '';
      if (reply.passport) {
        try {
          passportFlow = JSON.parse(reply.passport).account_flow || '';
        } catch (_) {}
      }
      if (isWrite && (reply.verify || reply.bdturing || passportFlow === 'verify')) {
        try {
          // 已在 runExclusive 内，必须走不加锁的内部方法，避免串行队列自锁。
          await this._openWindowUnlocked({
            url: options.verifyUrl || 'https://www.douyin.com/',
          });
        } catch (_) {}
      }

      return { ...reply, cookies };
    });
  }

  // 打开（或置前）真实抖音窗口，供用户扫码登录或完成人机验证。
  async openWindow({ url = 'https://www.douyin.com/', cookies = null } = {}) {
    return this.runExclusive(() =>
      this._openWindowUnlocked({ url, cookies }),
    );
  }

  async _openWindowUnlocked({ url = 'https://www.douyin.com/', cookies = null } = {}) {
    await this.ensureStarted();
    const parsed = new URL(url);
    if (parsed.hostname !== 'douyin.com' && !parsed.hostname.endsWith('.douyin.com')) {
      throw new Error('只允许打开抖音域名页面');
    }
    if (cookies && Object.keys(cookies).length) {
      await this._syncBefore(cookies);
    } else {
      // 即便不推 Cookie，也先确认 CDP 与当前页仍连在抖音域上（用户可能关过标签页）。
      await this._ensureDouyinTab();
    }
    const currentUrl = String((await this.cdp.evaluate('location.href', 5000)) || '');
    if (currentUrl.split('#')[0] !== url.split('#')[0] && url !== 'https://www.douyin.com/') {
      await this.cdp.send('Page.navigate', { url });
      await this._waitForDocument(12000);
    }
    // /json/activate 比 CDP Browser domain 在各版本 Chromium 上都稳定。
    if (this.targetId) {
      try {
        await fetchJson(
          `http://127.0.0.1:${this.debugPort}/json/activate/${encodeURIComponent(this.targetId)}`,
          2000,
        );
      } catch (_) {}
    }
    try {
      await this.cdp.send('Page.bringToFront');
    } catch (_) {}
    return { ok: true, cookies: await this._exportCookies() };
  }

  async pullCookies() {
    return this.runExclusive(async () => {
      await this.ensureStarted();
      return this._exportCookies();
    });
  }

  // 优雅关闭本桥拉起的浏览器（Browser.close），避免 child.kill() 强杀留下脏 profile 锁。
  async dispose() {
    const port = this.debugPort;
    const child = this.child;
    const owned = this.ownsProcess;
    this._dropConnection();
    this.child = null;
    this.ownsProcess = false;
    this.debugPort = 0;
    if (!owned || !port) return;

    try {
      await closeBrowserGracefully(port, 2000);
    } catch (_) {}
    if (child && child.exitCode === null) {
      const exited = await Promise.race([
        new Promise((resolve) => child.once('exit', () => resolve(true))),
        sleep(1500).then(() => false),
      ]);
      if (!exited) {
        try {
          child.kill();
        } catch (_) {}
      }
    }
  }

  // process exit 事件内无法等待 Promise 时的同步兜底。
  disposeSync() {
    if (this.ownsProcess && this.child && this.child.exitCode === null) {
      try {
        this.child.kill();
      } catch (_) {}
    }
  }
}

module.exports = { DouyinPageBridge, findBrowserExecutable };
