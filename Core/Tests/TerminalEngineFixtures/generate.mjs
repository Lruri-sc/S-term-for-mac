// 用原版引擎算出期望值，写到 expected.json。
//
//   node generate.mjs <装好依赖的 chloe-term 目录>
//
// 快照的写法、installHooks 和 TerminalEngineTests/Support 里的一一对应，要改得一起改。
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { randomScenario } from './random.mjs';
import { groups } from './scenarios.mjs';

const chloeTerm = process.argv[2];
if (!chloeTerm) {
  console.error('用法: node generate.mjs <chloe-term 目录>');
  process.exit(2);
}
const load = (relative) => import(pathToFileURL(path.resolve(chloeTerm, relative)).href);
const { Terminal } = await load('node_modules/@xterm/headless/lib-headless/xterm-headless.mjs');
const { Unicode11Addon } = await load('node_modules/@xterm/addon-unicode11/lib/addon-unicode11.mjs');

function createTerminal(cols, rows, scrollback = 0) {
  const term = new Terminal({ cols, rows, scrollback, allowProposedApi: true, logLevel: 'off' });
  term.loadAddon(new Unicode11Addon());
  term.unicode.activeVersion = '11';
  return term;
}

/** write() 平时要等下一个定时器，刚有过用户输入时才当场解析；这里要的就是当场 */
function write(term, text) {
  term._core._writeBuffer.handleUserInput();
  term.write(text);
}

const range = (count, valueAt) => Array.from({ length: count }, (_, i) => valueAt(i));

// --- 快照 -------------------------------------------------------------------

/** 看得见、不会和别的混淆的字符原样写，其余写码元 */
const PLAIN = /^[\x20-\x7e\u2500-\u25ff\u4e00-\u9fff\u{1f300}-\u{1faff}]$/u;

/** 每列一个符号：· 没写过字，› 宽字符的后半格，{码元.码元:宽度} 组合字符和看不见的字符（宽度 1 省略） */
function cellSymbol(cell) {
  const chars = cell.getChars();
  const width = cell.getWidth();
  if (!chars && width === 1) return '·';
  if (!chars && width === 0) return '›';
  if (PLAIN.test(chars) && width > 0) return chars;
  const units = range(chars.length, (i) => chars.charCodeAt(i).toString(16)).join('.');
  return width === 1 ? `{${units}}` : `{${units}:${width}}`;
}

function colorName(isPalette, isRGB, value) {
  return isPalette ? `P${value}` : isRGB ? '#' + value.toString(16).padStart(6, '0') : `default(${value})`;
}

function cellStyle(term, cell) {
  const words = ['Bold', 'Dim', 'Italic', 'Blink', 'Inverse', 'Invisible', 'Strikethrough', 'Overline']
    .filter((flag) => cell['is' + flag]()).map((flag) => flag.toLowerCase());
  if (!cell.isFgDefault()) words.push('fg=' + colorName(cell.isFgPalette(), cell.isFgRGB(), cell.getFgColor()));
  if (!cell.isBgDefault()) words.push('bg=' + colorName(cell.isBgPalette(), cell.isBgRGB(), cell.getBgColor()));
  if (cell.isUnderline()) {
    const color = colorName(cell.isUnderlineColorPalette(), cell.isUnderlineColorRGB(), cell.getUnderlineColor());
    words.push(`underline=${cell.getUnderlineStyle()}/${color}`);
  }
  const { urlId } = cell.extended;
  if (urlId) words.push(`link=${urlId}:${term._core._oscLinkService.getLinkData(urlId).uri}`);
  return words.join(' ');
}

/** 只列和初始状态不同的 */
function modeNames(term) {
  const { modes } = term;
  const names = Object.entries({
    cursorKeys: modes.applicationCursorKeysMode, keypad: modes.applicationKeypadMode, paste: modes.bracketedPasteMode,
    insert: modes.insertMode, origin: modes.originMode, reverseWrap: modes.reverseWraparoundMode, focus: modes.sendFocusMode,
    sync: modes.synchronizedOutputMode, noWrap: !modes.wraparoundMode, cursorHidden: term._core.coreService.isCursorHidden
  }).filter(([, isOn]) => isOn).map(([name]) => name);
  return modes.mouseTrackingMode === 'none' ? names : [...names, 'mouse=' + modes.mouseTrackingMode];
}

function snapshot(term, log) {
  const buffer = term.buffer.active;
  const out = [`${buffer.type} cursor=${buffer.cursorX},${buffer.cursorY} base=${buffer.baseY} view=${buffer.viewportY}`];
  const modes = modeNames(term);
  if (modes.length) out.push('modes ' + modes.join(' '));
  for (let y = 0; y < buffer.length; y += 1) {
    const line = buffer.getLine(y);
    const cells = range(line.length, (x) => line.getCell(x));
    out.push(`${y}${line.isWrapped ? '+' : ' '}|${cells.map(cellSymbol).join('')}|`);
    // 样式相同的连续几格合成一条，没有样式的不列
    const styles = cells.map((cell) => cellStyle(term, cell));
    for (let start = 0, x = 1; x <= styles.length; x += 1) {
      if (x < styles.length && styles[x] === styles[start]) continue;
      if (styles[start]) out.push(`  [${start}-${x - 1}] ${styles[start]}`);
      start = x;
    }
  }
  return out.concat(log.take());
}

// --- 事件 -------------------------------------------------------------------

/** 连着重复的合成一条，写 xN */
class EventLog {
  #events = [];
  add(text) {
    const last = this.#events.at(-1);
    if (last?.text === text) last.count += 1;
    else this.#events.push({ text, count: 1 });
  }
  take() {
    return this.#events.splice(0).map(({ text, count }) => `event ${text}${count > 1 ? ` x${count}` : ''}`);
  }
}

const readable = (text) => text.replace(/[\x00-\x1f\x7f-\x9f]/g, (ch) => '\\x' + ch.charCodeAt(0).toString(16).padStart(2, '0'));

function listen(term, log, { events, echoesTitle }) {
  term.onData((data) => log.add('data ' + readable(data)));
  term.onBell(() => log.add('bell'));
  term.onTitleChange((title) => {
    log.add('title ' + readable(title));
    if (echoesTitle) term.write(title);
  });
  if (!events) return;
  term.onScroll((position) => log.add('scroll ' + position));
  term.onLineFeed(() => log.add('lineFeed'));
  term.onCursorMove(() => log.add('cursorMove'));
  term.onWriteParsed(() => log.add('writeParsed'));
  let normalLines;
  const watchTrim = () => {
    const { lines } = term._core.buffers.normal;
    if (lines === normalLines) return false;
    normalLines = lines;
    lines.onTrim((amount) => log.add('trim ' + amount));
    return true;
  };
  watchTrim();
  term.buffer.onBufferChange((buffer) => {
    log.add('bufferChange ' + buffer.type);
    if (watchTrim()) log.add('normalBufferReplaced');
  });
}

function installHooks(term, log) {
  const describe = (params) => params.map((p) => (Array.isArray(p) ? ':' : ';') + [p].flat().join(':')).join('').slice(1);
  const { parser } = term;
  return [
    parser.registerCsiHandler({ final: 'm' }, (params) => { log.add('first m ' + describe(params)); return params[0] === 3; }),
    parser.registerCsiHandler({ final: 'm' }, (params) => { log.add('second m ' + describe(params)); return params[0] === 1; }),
    parser.registerCsiHandler({ final: 't' }, (params) => { log.add('t ' + describe(params)); return false; }),
    parser.registerOscHandler(7, (data) => { log.add(`osc7 [${readable(data)}]`); return true; }),
    parser.registerDcsHandler({ intermediates: '+', final: 'q' }, (data, params) => { log.add(`dcs+q ${describe(params)} [${readable(data)}]`); return true; }),
    parser.registerEscHandler({ final: '7' }, () => { log.add('esc7'); return false; })
  ];
}

// --- 场景 -------------------------------------------------------------------

function run({ cols, rows, scrollback, ...options }, steps, unitByUnit = false) {
  const term = createTerminal(cols, rows, scrollback);
  const log = new EventLog();
  listen(term, log, options);
  const hooks = options.hooks ? installHooks(term, log) : [];
  const actions = {
    write: (text) => (unitByUnit ? text.split('') : [text]).forEach((part) => write(term, part)),
    units: (...codeUnits) => actions.write(String.fromCharCode(...codeUnits)),
    repeated: (text, times) => actions.write(text.repeat(times)),
    resize: (...size) => term.resize(...size),
    scrollback: (value) => { term.options.scrollback = value; },
    scrollLines: (amount) => term.scrollLines(amount),
    disposeHook: (index) => hooks[index].dispose(),
    clear: () => term.clear(),
    reset: () => term.reset()
  };
  const snapshots = [];
  for (const [kind, ...args] of steps) {
    if (kind === 'snapshot') snapshots.push(snapshot(term, log));
    else actions[kind](...args);
  }
  return snapshots;
}

function expectedScenario([name, options, ...rest]) {
  const steps = rest.map((step) => (typeof step === 'string' ? ['write', step] : step));
  if (steps.at(-1)[0] !== 'snapshot') steps.push(['snapshot']);
  const snapshots = run(options, steps);

  // Swift 那边会把同一段输入切碎了再跑一遍。先确认原版切碎了结果也一样（事件的次数本来就不同，不比）
  const quiet = { ...options, events: false };
  if (!options.dependsOnChunks) assert.deepEqual(run(quiet, steps, true), run(quiet, steps), name);

  const { cols, rows, scrollback = 0, ...flags } = options;
  return {
    name, cols, rows, scrollback, flags: Object.keys(flags).filter((flag) => flags[flag]),
    steps: steps.map((step) => (step[0] === 'write' ? step[1] : step)), snapshots
  };
}

/** 原版碰上缺行会抛异常、从此卡死。那种没有可比的结果，跳过 */
function randomScenarios(count) {
  const scenarios = [];
  for (let seed = 1; scenarios.length < count; seed += 1) {
    const scenario = randomScenario(seed);
    try {
      scenarios.push(expectedScenario(scenario));
    } catch (error) {
      if (!(error instanceof TypeError)) throw error;
    }
  }
  return scenarios;
}

// --- 表 ---------------------------------------------------------------------

/** 只记值变了的地方："起点:值 起点:值 …"，起点是十六进制 */
function runs(count, valueAt) {
  const out = [];
  let previous;
  for (let i = 0; i < count; i += 1) {
    const value = valueAt(i);
    if (value !== previous) out.push(`${i.toString(16)}:${value}`);
    previous = value;
  }
  return out.join(' ');
}

function widthTable(version) {
  const provider = createTerminal(2, 1)._core.unicodeService._providers[version];
  return runs(0x110000, (codePoint) => provider.wcwidth(codePoint));
}

function transitionTable() {
  const { table } = createTerminal(2, 1)._core._inputHandler._parser._transitions;
  return runs(table.length, (i) => table[i]);
}

/** 各字符集里 0x20–0x7e 打出来的样子 */
function charsetTable() {
  return Object.fromEntries([...'0AB4C5RQKYE6ZH7='].map((flag) => {
    const term = createTerminal(95, 1);
    write(term, `\x1b(${flag}` + String.fromCharCode(...range(95, (i) => 0x20 + i)));
    return [flag, term.buffer.active.getLine(0).translateToString()];
  }));
}

function colorTable() {
  const term = createTerminal(2, 1);
  let color;
  term._core._inputHandler.onColor(([request]) => { color = request.color; });
  return ['rgb:f/0/8', 'rgb:ff/00/80', 'rgb:fff/000/800', 'rgb:ffff/0000/8000', 'RGB:Ab/cD/eF', 'rgb:1/23/4', 'rgb:/0/0', 'rgb:1/2',
    'rgb:12345/00000/00000', 'rgb:gg/00/00', '#f08', '#ff0080', '#fff000800', '#ffff00008000', '#ABCDEF', '#ff', '#ff00800', '#gg0080', 'red', '']
    .map((spec) => {
      color = null;
      write(term, `\x1b]10;${spec}\x07`);
      return { spec, rgb: color };
    });
}

/** 改颜色、查颜色、恢复颜色的 OSC 各自报出什么 */
function colorRequestTable() {
  const term = createTerminal(2, 1);
  const names = ['report', 'set', 'restore'];
  let events;
  term._core._inputHandler.onColor((requests) => {
    events.push(requests.map(({ type, index, color }) => [names[type], index, color?.join(',')].filter((word) => word !== undefined).join(' ')).join('; '));
  });
  return ['4;1;?', '4;1;#f00', '4;1;#f00;2;?;3;rgb:0/f/0', '4;1', '4;;?', '4;256;?', '4;-1;?', '4;x;?', '4;1;red;2;?', '4;1;?;', '4; 1;?', '4;0x1;?',
    '10;?', '10;#f00', '10;?;#0f0;?', '10;#f00;#0f0;#00f;#fff', '10;;?', '10;red;?', '11;?', '11;?;?;?', '12;?;?', '10', '10;',
    '104', '104;', '104;1', '104;1;2;300;x;5', '110', '110;1', '111', '112']
    .map((input) => {
      events = [];
      write(term, `\x1b]${input}\x07`);
      return { input, events };
    });
}

/** 内容攒到多长还会交给处理函数，没交是 null。next 是紧接着再来一条短的 */
function payloadLimitTable() {
  const limit = 10_000_000;
  return ['\x1b]7;', '\x1bP+q'].flatMap((introducer) => [limit, limit + 1].map((length) => {
    const term = createTerminal(2, 1);
    let received;
    term.parser.registerOscHandler(7, (data) => { received = data.length; return true; });
    term.parser.registerDcsHandler({ intermediates: '+', final: 'q' }, (data) => { received = data.length; return true; });
    const send = (payload) => {
      received = null;
      write(term, introducer + payload + '\x1b\\');
      return received;
    };
    return { introducer, length, received: send('x'.repeat(length)), next: send('ab') };
  }));
}

/** 一行里有宽字符、组合字符、写进去的空格、没写过的格子，取各种范围的文字 */
function textTable() {
  const input = 'a中e\u0301 \x1b[2C\u{1f600} ';
  const cols = 12;
  const term = createTerminal(cols, 1);
  write(term, input);
  const line = term.buffer.active.getLine(0);
  const slices = [];
  for (const trimRight of [false, true]) {
    for (let start = 0; start <= cols; start += 1) {
      for (let end = 0; end <= cols + 1; end += 1) {
        const text = Buffer.from(line.translateToString(trimRight, start, end), 'utf16le').toString('hex');
        slices.push(`${trimRight ? 1 : 0} ${start} ${end} ${text}`);
      }
    }
  }
  return { input, cols, codes: range(cols, (x) => line.getCell(x).getCode()), slices };
}

const scenarios = Object.fromEntries(Object.entries(groups).map(([group, list]) => [group, list.map(expectedScenario)]));
scenarios['随机序列'] = randomScenarios(200);
const tables = {
  widths: { 6: widthTable('6'), 11: widthTable('11') },
  transitions: transitionTable(), charsets: charsetTable(), colors: colorTable(),
  colorRequests: colorRequestTable(), payloadLimits: payloadLimitTable(), text: textTable()
};
const output = path.join(path.dirname(fileURLToPath(import.meta.url)), 'expected.json');
// 一个场景、一张表占一行，改动时好看出动了哪些
const oneLineEach = (object, write) => Object.entries(object).map(([key, value]) => `${JSON.stringify(key)}: ${write(value)}`).join(',\n');
const list = (items) => `[\n${items.map((item) => JSON.stringify(item)).join(',\n')}\n]`;
fs.writeFileSync(output, `{\n"scenarios": {\n${oneLineEach(scenarios, list)}\n},\n"tables": {\n${oneLineEach(tables, JSON.stringify)}\n}\n}\n`);
console.log(`${Object.values(scenarios).flat().length} 个场景 → ${output}`);
