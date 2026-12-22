// 用原版（它的 Electron、页面和 main.js）算出期望值，就地改写同目录的 css.json 和 node.json。
//
//   <chloe-term>/node_modules/.bin/electron --force-color-profile=srgb --force-device-scale-factor=2 generate.js <chloe-term>
//
// 用例的输入就存在这两个文件里：要加一条，照着写一条只有输入的，再跑一遍。
// 系统色跟着系统设置走，要在浅色外观、默认强调色下生成。
'use strict';
const { app, BrowserWindow, nativeImage } = require('electron');
const { StringDecoder } = require('node:string_decoder');
const { fileURLToPath, pathToFileURL } = require('node:url');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

// 这两个开关决定画出来的颜色和取整的粒度，而且只有写在命令行上才生效
for (const name of ['force-color-profile', 'force-device-scale-factor']) {
  if (app.commandLine.hasSwitch(name)) continue;
  console.error(`少了 --${name}，用法见文件开头`);
  process.exit(2);
}
const chloeTerm = path.resolve(process.argv.at(-1));
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'terminal-host-fixtures-'));
app.setPath('userData', path.join(temporary, 'profile'));

// --- 在原版页面里执行的 -------------------------------------------------------

const inPage = {
  /** 一个 333×217 的盒子，里面放量东西用的元素；百分比都以它为基准 */
  prepare: () => {
    const host = document.createElement('div');
    host.id = 'host';
    host.style.cssText = 'position:fixed;left:0;top:0;width:333px;height:217px';
    host.innerHTML = '<div id="box"></div><div id="line">x</div><div id="colored"></div><span class="cursor"></span><span id="inverse"></span>';
    host.querySelector('.cursor').style.cssText = 'position:absolute;margin:0';
    host.querySelector('#inverse').style.cssText = 'color:var(--bg-color);background-color:var(--text-color)';
    document.getElementById('terminal-container').appendChild(host);
  },

  /** 换字体和字号，返回换算相对单位要用的量（设备像素） */
  setContext: (font, fontSize, lineHeight) => {
    const host = document.getElementById('host'), box = document.getElementById('box');
    Object.assign(host.style, { fontFamily: font, fontSize, lineHeight });
    const unit = (name) => {
      box.style.cssText = 'position:absolute;margin-left:1' + name;
      return box.computedStyleMap().get('margin-left').value * devicePixelRatio;
    };
    return {
      viewportWidth: innerWidth, viewportHeight: innerHeight, devicePixelRatio,
      fontSize: unit('em'), xHeight: unit('ex'), zeroAdvance: unit('ch'), ideographAdvance: unit('ic'), capHeight: unit('cap'), lineHeight: unit('lh')
    };
  },

  /** 宽度（非负长度）和纵向位移（可以是负的）；不合法为 null */
  lengths: (texts) => {
    const box = document.getElementById('box');
    return texts.map((text) => {
      box.style.cssText = 'position:absolute;height:41.3px;width:var(--x);transform:translateY(var(--x))';
      box.style.setProperty('--x', text);
      const style = getComputedStyle(box);
      const matrix = style.transform === 'none' ? [0] : style.transform.slice(7, -1).split(',');
      return {
        width: CSS.supports('padding-left', text) ? parseFloat(style.width) : null,
        offset: CSS.supports('transform', `translateY(${text})`) ? +matrix.at(-1) : null
      };
    });
  },

  lineHeights: (texts) => {
    const line = document.getElementById('line');
    return texts.map((text) => {
      line.style.cssText = 'line-height:var(--x)';
      line.style.setProperty('--x', text);
      return CSS.supports('line-height', text) ? line.getBoundingClientRect().height : null;
    });
  },

  families: (texts) => texts.map((text) => CSS.supports('font-family', text)),

  colors: (texts) => {
    const element = document.getElementById('colored');
    return texts.map((text) => {
      element.style.cssText = 'color:var(--x)';
      element.style.setProperty('--x', text);
      return CSS.supports('color', text) ? getComputedStyle(element).color : null;
    });
  },

  /** 把颜色铺成一格格的，好截图取样；返回一行几格 */
  paintColors: (texts) => {
    const grid = document.createElement('div');
    grid.id = 'grid';
    grid.style.cssText = 'position:fixed;inset:0;background:#fff;color:#000;z-index:1';
    const columns = Math.floor(innerWidth / 4);
    texts.forEach((text, index) => {
      const cell = document.createElement('i');
      cell.style.cssText = `position:absolute;width:4px;height:4px;left:${(index % columns) * 4}px;top:${Math.floor(index / columns) * 4}px;background-color:var(--x)`;
      cell.style.setProperty('--x', text);
      grid.appendChild(cell);
    });
    document.body.appendChild(grid);
    return columns;
  },

  removeGrid: () => document.getElementById('grid').remove(),

  /** 走原版收到配置和加减字号的那条路，量最后落到元素上的样子 */
  styles: (list) => {
    const element = (selector) => document.querySelector(selector);
    const cursor = element('#host .cursor');
    const color = (selector, property) => getComputedStyle(element(selector))[property];
    Object.assign(element('#host').style, { fontFamily: '', fontSize: '', lineHeight: '' });
    element('#line').style.cssText = '';
    const sizes = () => {
      const style = getComputedStyle(cursor);
      const matrix = style.transform === 'none' ? [0] : style.transform.slice(7, -1).split(',');
      return [color('#terminal-container', 'fontSize'), style.width, style.height, matrix.at(-1)].map(parseFloat);
    };
    return list.map(({ settings, zoomSteps }) => {
      fontZoom = 0;
      window.applySettings({ ...settings, fonts: [], scrollback: 1200, backgroundImage: '' });
      cursor.style.backgroundColor = cursorColor;
      return {
        fontFamily: getComputedStyle(document.documentElement).getPropertyValue('--font-family').trim(),
        lineHeight: element('#line').getBoundingClientRect().height,
        textColor: color('#terminal-container', 'color'), backgroundColor: color('body', 'backgroundColor'),
        inverseTextColor: color('#inverse', 'color'), inverseBackgroundColor: color('#inverse', 'backgroundColor'), cursorColor: color('#host .cursor', 'backgroundColor'),
        textColorSpec: themeColorSpec('fg'), backgroundColorSpec: themeColorSpec('bg'),
        sizes: [sizes(), ...zoomSteps.map((step) => { changeFontSize(step); return sizes(); })]
      };
    });
  }
};

async function generateCSS(tables) {
  const window = new BrowserWindow({ show: false, useContentSize: true, width: 800, height: 568, webPreferences: { backgroundThrottling: false } });
  await window.loadURL('about:blank');              // 还没有页面的时候调试命令没人应
  const devtools = window.webContents.debugger;
  devtools.attach();
  await devtools.sendCommand('Page.enable');
  // 页面离了主进程也要能跑起来；收配置的回调留下来，直接喂给它
  await devtools.sendCommand('Page.addScriptToEvaluateOnNewDocument', {
    source: 'window.terminalAPI = new Proxy({}, { get: (_, name) => (callback) => { if (name === "onApplySettings") window.applySettings = callback; } })'
  });
  await window.loadFile(path.join(chloeTerm, 'index.html'));
  const run = async (name, ...args) => window.webContents.executeJavaScript(`(${inPage[name]})(...${JSON.stringify(args)})`);
  const texts = (table) => tables[table].map((row) => row.text);
  const fill = (table, values) => tables[table].forEach((row, index) => Object.assign(row, values(index)));
  await run('prepare');

  const lengths = [], lineHeights = [];
  tables.contexts = [];
  for (const [font, fontSize, lineHeight, width, height] of [['Menlo', '22px', '1.3', 800, 568], ['Helvetica', '17.3px', '1.47', 1013, 577]]) {
    window.setContentSize(width, height);
    while (await window.webContents.executeJavaScript('innerWidth') !== width) await new Promise((done) => setTimeout(done, 20));
    tables.contexts.push(await run('setContext', font, fontSize, lineHeight));
    lengths.push(await run('lengths', texts('lengths')));
    lineHeights.push(await run('lineHeights', texts('lineHeights')));
  }
  const both = (values) => values[0] === null ? null : values;
  fill('lengths', (i) => ({ width: both(lengths.map((list) => list[i].width)), offset: both(lengths.map((list) => list[i].offset)) }));
  fill('lineHeights', (i) => ({ height: both(lineHeights.map((list) => list[i])) }));

  const families = await run('families', texts('families'));
  fill('families', (i) => ({ isValid: families[i] }));

  const computed = await run('colors', texts('colors'));
  const columns = await run('paintColors', texts('colors').map((text, i) => computed[i] === null ? 'transparent' : text));
  const { data } = await devtools.sendCommand('Page.captureScreenshot', { format: 'png' });
  await run('removeGrid');
  const picture = nativeImage.createFromBuffer(Buffer.from(data, 'base64'));
  const bitmap = picture.toBitmap(), rowBytes = picture.getSize().width * 4;
  const pixel = (index) => {
    const offset = (Math.floor(index / columns) * 8 + 4) * rowBytes + ((index % columns) * 8 + 4) * 4;
    return [bitmap[offset + 2], bitmap[offset + 1], bitmap[offset]];
  };
  fill('colors', (i) => ({ computed: computed[i], painted: computed[i] === null ? null : pixel(i) }));

  const styles = await run('styles', tables.styles.map(({ settings, zoomSteps }) => ({ settings, zoomSteps })));
  tables.styles.forEach((row, i) => { row.expected = styles[i]; });
  window.destroy();
}

// --- 主进程里的 --------------------------------------------------------------

/** main.js 里 Electron 起来之前的那些函数，原样取出来 */
function loadMainProcessFunctions() {
  const source = fs.readFileSync(path.join(chloeTerm, 'main.js'), 'utf8');
  const quiet = { log() {}, warn() {}, error() {} };
  const stub = (name) => name === 'electron' ? { app: { getVersion: () => '1.0.0' } } : name === 'node-pty' ? {} : require(name);
  return new Function('require', '__dirname', 'console', source.slice(0, source.indexOf('function cleanupSession')) + '\nreturn { readSettings, buildTerminalEnv };')(stub, chloeTerm, quiet);
}

const bits = (number) => Number.isNaN(number) ? 'nan' : new BigUint64Array(new Float64Array([number]).buffer)[0].toString(16);
const attempt = (body) => { try { return body(); } catch { return null; } };
/** 和 Swift 测试里 description(of:) 的写法一致；数字写成位模式，-0 和无穷大才分得清 */
const describe = (value) => typeof value === 'number' ? bits(value)
  : typeof value === 'string' ? `"${value.toWellFormed()}"`
  : Array.isArray(value) ? `[${value.map(describe).join(',')}]`
  : value && typeof value === 'object' ? `{${Object.keys(value).sort().map((key) => describe(key) + ':' + describe(value[key])).join(',')}}`
  : String(value);

function generateNode(tables) {
  const { readSettings, buildTerminalEnv } = loadMainProcessFunctions();
  for (const row of tables.parseFloat) row.bits = bits(parseFloat(row.text));
  for (const row of tables.trim) row.result = row.text.trim();
  for (const row of tables.numberText) row.text = String(new Float64Array(new BigUint64Array([BigInt('0x' + row.bits)]).buffer)[0]);
  for (const row of tables.json) row.value = attempt(() => describe(JSON.parse(row.text)));
  for (const row of tables.join) row.result = path.join(...row.parts);
  for (const row of tables.fileURL) row.result = fileURLToPath(pathToFileURL(row.path));
  for (const row of tables.utf8) {
    const decoder = new StringDecoder('utf8');
    const codePoints = (text) => Array.from(text, (character) => character.codePointAt(0));
    row.output = [...row.chunks.map((hex) => codePoints(decoder.write(Buffer.from(hex, 'hex')))), codePoints(decoder.end())];
  }

  const home = path.join(temporary, 'home');
  process.env.HOME = home;
  for (const row of tables.settings) {
    // 同样的目录树 Swift 测试里也会建一份
    fs.rmSync(home, { recursive: true, force: true });
    fs.mkdirSync(path.join(home, 'chloe-term/sub'), { recursive: true });
    for (const file of ['up.png', 'chloe-term/bg.png', 'chloe-term/a b#c?d%.png', 'chloe-term/中文.png']) fs.writeFileSync(path.join(home, file), '');
    fs.writeFileSync(path.join(home, 'chloe-term/config.txt'), row.file);
    const { fonts, backgroundImage, ...settings } = readSettings();
    row.settings = { ...settings, backgroundImage: backgroundImage && fileURLToPath(backgroundImage).replace(home, '~') };
  }

  for (const row of tables.environment) {
    for (const name of Object.keys(process.env)) delete process.env[name];
    for (const [name, value] of row.inherited) process.env[name] = value;
    const result = buildTerminalEnv();
    result.PWD = result.HOME;                       // node-pty 拉起 shell 时写的
    result.USER = 'me';
    row.result = Object.entries(result);
  }

  for (const row of tables.lastLogin) {
    process.env.TZ = row.timeZone;
    const now = new Date(row.time * 1000);
    row.text = `${now.toDateString()} ${now.toTimeString().split(' ')[0]}`;
  }
}

// -----------------------------------------------------------------------------

/** 一行一条，非 ASCII 全转义，改动看得清 */
function save(file, tables) {
  const row = (value) => JSON.stringify(value).replace(/[^\x20-\x7e]/g, (unit) => '\\u' + unit.charCodeAt(0).toString(16).padStart(4, '0'));
  const table = ([name, rows]) => `${JSON.stringify(name)}: [\n${rows.map(row).join(',\n')}\n]`;
  fs.writeFileSync(file, `{\n${Object.entries(tables).map(table).join(',\n')}\n}\n`);
}

app.on('window-all-closed', () => {});
app.whenReady().then(async () => {
  app.dock?.hide();
  for (const [name, generate] of [['css.json', generateCSS], ['node.json', generateNode]]) {
    const file = path.join(__dirname, name);
    const tables = JSON.parse(fs.readFileSync(file, 'utf8'));
    await generate(tables);
    save(file, tables);
  }
}).catch((error) => {
  console.error(error);
  process.exitCode = 1;
}).finally(() => {
  fs.rmSync(temporary, { recursive: true, force: true });
  app.exit(process.exitCode);
});
