// 随机拼出来的场景，补手写的顾不到的组合。同一个种子每次拼出来的都一样。
import { clear, reset, resize, scrollLines, setScrollback, snapshot } from './steps.mjs';

const CSI = '\x1b[';

/** 线性同余发生器：返回 [0, n) 的整数 */
function randomSource(seed) {
  let state = seed;
  return (n) => {
    state = (Math.imul(state, 1103515245) + 12345) >>> 0;
    return (state >>> 8) % n;
  };
}

export function randomScenario(seed) {
  const below = randomSource(seed);
  const pick = (list) => list[below(list.length)];
  const repeat = (count, make) => Array.from({ length: count }, make).join('');
  const cols = 2 + below(9);
  const rows = 1 + below(5);
  const count = () => pick(['', '', '0', '1', '2', '3', '5', '99']);

  const writes = [
    () => repeat(1 + below(cols + 4), () => pick(['a', 'b', 'c', 'd', ' ', '中', '文', '\u{1f600}', '\u0301'])),
    () => repeat(1 + below(cols + 4), () => pick([...'abcdefgh'])),
    () => pick(['\r\n', '\r\n', '\n', '\r', '\b', '\t', '\x1bD', '\x1bE', '\x1bM', '\x1bH', '\x1b7', '\x1b8']),
    () => `${CSI}${1 + below(rows + 1)};${1 + below(cols + 1)}H`,
    () => `${CSI}${count()}${pick([...'@ABCDEFGIJKLMPSTXZ`abdeg', ' @', ' A', "'}", "'~"])}`,
    () => `${CSI}${pick(['', '?'])}${below(3)}${pick(['J', 'K'])}`,
    () => `${CSI}${pick(['', '1', '2', '3'])};${pick(['', '2', '3', '4'])}r`,
    () => `${CSI}${pick(['4', '20', '?6', '?7', '?45', '?47', '?1047', '?1048', '?1049'])}${pick(['h', 'l'])}`,
    () => `${CSI}${pick(['', '1', '7', '22', '31', '39', '44', '4:3', '4', '24', '38;5;200', '48;2;1;2;3', '58;5;9', '59', '1;4;33;45'])}m`,
    () => `${CSI}${pick(['0', '1'])}"q`,
    () => `\x1b]8;${pick(['', 'id=1', 'id=2'])};${pick(['', '', 'http://a', 'http://b'])}\x07`,
    () => pick(['\x1b(0', '\x1b(B', '\x1b)0', '\x0e', '\x0f']),
    () => `${CSI}${pick(['6n', '?6n', '3J', '3J', '3J'])}`,
    () => pick(['\x1bc', `${CSI}!p`, '\x1b#8', `${CSI}4h`])
  ];
  const actions = [
    () => resize(2 + below(11), 1 + below(6)), () => resize(2 + below(11), 1 + below(6)), () => resize(2 + below(11), rows),
    () => scrollLines(below(7) - 4), () => setScrollback(below(6)), () => clear, () => reset
  ];

  const steps = [];
  for (let round = 0; round < 4; round += 1) {
    steps.push(repeat(4 + below(12), () => pick(writes)()), pick(actions)());
  }
  return [`种子 ${seed}`, { cols, rows, scrollback: below(6), events: seed % 2 === 0 }, ...steps, snapshot, repeat(8, () => pick(writes)())];
}
