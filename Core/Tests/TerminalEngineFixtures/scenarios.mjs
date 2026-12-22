// 引擎测试的场景：组名 → [名字, 选项, 步骤…]。期望值由 generate.mjs 跑原版得到，这里只写输入。
//
// 步骤是字符串时写进终端，其余见 steps.mjs。没写 snapshot 的场景，跑完拍一次快照。
// 选项除了尺寸和历史行数，还有几个开关：
//   events           全部事件都记进快照（不写时只记应答、标题、响铃）
//   hooks            装上几个自定义处理函数，见 generate.mjs 的 installHooks
//   echoesTitle      收到标题时，在回调里把它写回终端
//   dependsOnChunks  结果取决于一次写进多少，不拿切碎的输入再跑

import { clear, disposeHook, repeated, reset, resize, scrollLines, setScrollback, snapshot, units } from './steps.mjs';

const ESC = '\x1b';
const CSI = ESC + '[';
const ST = ESC + '\\';
const lines = (count, from = 1) => Array.from({ length: count }, (_, i) => `${from + i}\r\n`).join('');
const link = (uri, params = '') => `${ESC}]8;${params};${uri}${ST}`;
const at = (row, column) => `${CSI}${row};${column}H`;

const small = { cols: 6, rows: 3 };
const withHistory = { cols: 6, rows: 3, scrollback: 4 };
const everyEvent = { ...withHistory, events: true };

export const groups = {
  折行: [
    ['写满一行不折，再来一个字才折', small, 'abcdef', snapshot, 'g'],
    ['写满一行后的回车换行不多出空行', small, 'abcdef\r\ng'],
    ['写满一行后的换行，光标收回末列', small, 'abcdef\ng'],
    ['宽字符在末列放不下，整个挪到下一行，末列留空', small, 'abcde中x'],
    ['宽字符正好写满', small, 'abcd中', snapshot, 'x'],
    ['一行连着折几次', { cols: 4, rows: 5 }, 'abcdefghijklm'],
    ['在最后一行折行会滚动，新行带软折行标记', withHistory, '1\r\n2\r\nabcdefgh'],
    ['折行滚动和换行滚动交替，标记各归各的', withHistory, `${lines(3)}abcdefgh\r\n9`],
    ['关掉自动折行后一直改写末列', small, `${CSI}?7labcdefgh`],
    ['关掉自动折行后末列放不下宽字符，丢掉', small, `${CSI}?7labcdef中中g`],
    ['关掉自动折行后一次写进十几万个宽字符，每 131072 个码元切一段，切口处要补一次末列', { cols: 5, rows: 2, dependsOnChunks: true }, `${CSI}?7l.`, repeated('中', 131100)],
    ['明确换行到折下来的那一行，软折行标记清掉', small, `abcdefgh${at(1, 1)}\n`],
    ['从宽字符后半格开始写，前半格清空', small, `中文${at(1, 2)}x`],
    ['写到宽字符前半格为止，后半格清空', small, `中文${at(1, 1)}x`],
    ['宽字符盖在两个宽字符中间', small, `中文字${at(1, 2)}国`],
    ['插入模式把后面的字挤开，挤出行尾的丢掉', small, `abcdef${at(1, 3)}${CSI}4hXY`],
    ['插入模式把宽字符挤到只剩前半格，清空', small, `abcd中${at(1, 1)}${CSI}4hX`],
    ['插入模式下写宽字符', small, `abcdef${at(1, 2)}${CSI}4h中`]
  ],

  组合字符: [
    ['叠到前一个字上', small, 'e\u0301x'],
    ['叠到宽字符上', small, '中\u0301x'],
    ['一个字叠好几个', small, 'o\u0308\u0304\u0323x'],
    ['写满一行后仍叠到末列的字上', small, 'abcdee\u0301', snapshot, 'x'],
    ['行首没有前一个字，自成一格', small, '\u0301x'],
    ['中间隔了控制序列就不再叠上去', small, `e${CSI}m\u0301x`],
    ['分两次写入照样叠上去', small, 'e', '\u0301x'],
    ['零宽连字和肤色各按自己的宽度算', { cols: 12, rows: 2 }, '\u{1f468}\u200d\u{1f469}\u200d\u{1f467}|\u{1f44b}\u{1f3fd}|'],
    ['变体选择符不改宽度', small, '\u2764\ufe0fx1\ufe0f\u20e3'],
    ['改写组合字符所在的格子', small, `e\u0301x${at(1, 1)}a`],
    ['插入删除时跟着格子走', { cols: 8, rows: 2 }, `ae\u0301bc${at(1, 1)}${CSI}2@`, snapshot, `${CSI}3P`],
    ['搬走、擦掉之后，在原处写字叠字，旧的不冒出来', { cols: 8, rows: 2 }, `e\u0301o\u0308u\u0304中\u0301${at(1, 1)}${CSI}P`, snapshot, `${at(1, 4)}x\u0302y\u0302${at(1, 1)}${CSI}2X`, snapshot, `z${at(1, 2)}z\u0302`],
    ['重复打印连组合字符一起重复', { cols: 8, rows: 2 }, `e\u0301${CSI}3b`],
    ['重复打印代理对和它的组合字符', { cols: 10, rows: 2 }, `\u{1f600}\u0301${CSI}2b`],
    ['代理对拆在两次写入里', small, units(0x61, 0xd83d), units(0xde00, 0x62)],
    ['落单的代理项当普通字符', small, units(0x61, 0xde00, 0x62), units(0xd83d), 'c'],
    ['U+FEFF 丢掉', small, 'a\ufeffb', '\ufeffc'],
    ['软连字符、私用区、没分配的码点、零宽空格', { cols: 12, rows: 2 }, 'a\u00ad\ue0b0\u0378\uffff\u{10ffff}\u200bb']
  ],

  变宽变窄: [
    ['变窄时折开，变宽时并回来', { cols: 10, rows: 4, scrollback: 20 }, 'abcdefghij\r\nxy\r\n> ', resize(4, 4), snapshot, resize(10, 4)],
    ['光标所在的逻辑行不重排，放不下的截掉', { cols: 10, rows: 4, scrollback: 20 }, '1\r\nabcdefghij', resize(4, 4), snapshot, resize(12, 4)],
    ['宽字符落在新行尾，提前折行', { cols: 10, rows: 4, scrollback: 20 }, 'a中文字符\r\n', resize(4, 4), snapshot, resize(5, 4), snapshot, resize(10, 4)],
    ['变宽时宽字符落在新行尾，挪到下一段开头', { cols: 4, rows: 6, scrollback: 20 }, 'abcd中文字符\r\n', resize(5, 6), snapshot, resize(7, 6)],
    ['挨着的几个逻辑行各自重排', { cols: 4, rows: 6, scrollback: 20 }, 'abcdefgh\r\nABCDEFGH\r\n12345\r\n', resize(8, 6), snapshot, resize(3, 6)],
    ['已经折过的再变窄', { cols: 9, rows: 4, scrollback: 20 }, 'abcdefghijkl中文字符\r\n', resize(6, 4), snapshot, resize(4, 4), snapshot, resize(2, 4)],
    ['组合字符跟着走', { cols: 8, rows: 4, scrollback: 20 }, 'abe\u0301cdo\u0308fg\r\n', resize(3, 4), snapshot, resize(8, 4)],
    ['样式和链接跟着走', { cols: 8, rows: 4, scrollback: 20 }, `ab${CSI}4:3;58;5;9mcd${CSI}m${link('http://a')}efgh${link('')}\r\n`, resize(3, 4), snapshot, resize(8, 4)],
    ['行尾写过的空格算内容，没写过的不算', { cols: 8, rows: 4, scrollback: 20 }, 'ab      \r\nab\r\n', resize(4, 4)],
    ['变窄多出来的行挤掉最早的历史', { cols: 8, rows: 3, scrollback: 3, events: true }, `${lines(5)}abcdefgh\r\n`, resize(3, 3)],
    ['变窄时屏幕底下有空行，先用掉空行', { cols: 8, rows: 5, scrollback: 10 }, 'abcdefgh\r\n', resize(3, 5)],
    ['变宽时并掉的行，历史跟着变短', { cols: 4, rows: 3, scrollback: 10 }, `abcdefgh\r\n${lines(3)}`, resize(8, 3)],
    ['变矮时先去掉光标下面的空行', { cols: 6, rows: 5, scrollback: 10, events: true }, 'a\r\nb', resize(6, 3), snapshot, resize(6, 1)],
    ['变高时先拉回历史，没有历史了补空行', { cols: 6, rows: 2, scrollback: 10 }, lines(4), resize(6, 4), snapshot, resize(6, 8)],
    ['变矮又超过历史上限，从头上裁', { cols: 6, rows: 4, scrollback: 1, events: true }, lines(6), resize(6, 2)],
    ['保存的光标跟着调整', { cols: 8, rows: 4, scrollback: 10 }, `abcdefgh\r\nxy${ESC}7\r\n\r\n`, resize(4, 4), `${ESC}8!`],
    ['保存的光标夹在新的列数以内', { cols: 8, rows: 2 }, `${CSI}?1049h${at(1, 8)}${ESC}7`, resize(4, 2), `${ESC}8x`],
    ['滚动区重设成整屏', { cols: 6, rows: 4, scrollback: 10 }, `${CSI}2;3r`, resize(6, 5), `${at(5, 1)}\nx`],
    ['新的列从最后一个制表位起每 8 列补一个', { cols: 10, rows: 2 }, `${CSI}3g${at(1, 3)}${ESC}H`, resize(20, 2), '\r\ta\tb\tc'],
    ['尺寸下限是 2 列 1 行', small, 'abcdef', resize(1, 0), 'x'],
    ['一下子变到极宽、极高，再变回来', { cols: 10, rows: 4, scrollback: 20 }, 'abcdefghijklmn中文e\u0301字符\r\n> ', resize(2000, 1), resize(2, 300), resize(10, 4)]
  ],

  滚动区: [
    ['在底端换行，只滚区里的行', { cols: 6, rows: 5 }, `1\r\n2\r\n3\r\n4\r\n5${CSI}2;4r${at(4, 1)}\n${CSI}Sx`],
    ['顶端是第一行时，滚出去的行进历史', { cols: 6, rows: 4, scrollback: 5 }, `1\r\n2\r\n3\r\n4${CSI}1;3r${at(3, 1)}\n\nx`],
    ['在顶端反向换行，区里的行往下推', { cols: 6, rows: 5 }, `1\r\n2\r\n3\r\n4\r\n5${CSI}2;4r${at(2, 1)}${ESC}M${ESC}Mx`],
    ['光标在区外时换行不滚', { cols: 6, rows: 4 }, `1\r\n2\r\n3\r\n4${CSI}2;3r${at(4, 1)}\n\nx`],
    ['插入行、删除行', { cols: 6, rows: 5 }, `1\r\n2\r\n3\r\n4\r\n5${CSI}2;4r${at(3, 3)}${CSI}L`, snapshot, `${at(2, 3)}${CSI}2M`],
    ['光标在区外时插入行、删除行无效', { cols: 6, rows: 4 }, `1\r\n2\r\n3\r\n4${CSI}2;3r${at(4, 2)}${CSI}L${CSI}M`],
    ['光标在区底、刚写满一行时插入行', { cols: 4, rows: 4 }, `1\r\n2\r\nabcd${CSI}2;3r${at(3, 1)}abcd${CSI}Lx`],
    ['上滚补当前背景色，下滚补默认色', { cols: 4, rows: 4 }, `1\r\n2\r\n3\r\n4${CSI}44m${CSI}S`, snapshot, `${CSI}2T`],
    ['次数大于区高等于清空', { cols: 4, rows: 4 }, `1\r\n2\r\n3\r\n4${CSI}2;3r${CSI}99S`],
    ['原点模式：坐标相对滚动区，光标出不去', { cols: 6, rows: 5 }, `${CSI}2;4r${CSI}?6h${at(1, 1)}a${at(9, 9)}b${CSI}6n`],
    ['原点模式下相对移动会再加一次滚动区顶端', { cols: 6, rows: 6 }, `${CSI}2;6r${CSI}?6h${at(1, 1)}${CSI}Ca`],
    ['关掉原点模式，光标回到屏幕左上角', { cols: 6, rows: 5 }, `${CSI}2;4r${CSI}?6h${at(2, 2)}${CSI}?6la`],
    ['上下移动停在滚动区边上', { cols: 6, rows: 6 }, `${CSI}2;4r${at(3, 1)}${CSI}9Aa${at(3, 1)}${CSI}9Bb${at(6, 1)}${CSI}9Ac`],
    ['范围不成立的设置忽略', { cols: 6, rows: 4 }, `1\r\n2\r\n3\r\n4${CSI}2;3r${CSI}3;2r${CSI}4;4r${CSI}S`],
    ['底端超出屏幕就是整屏', { cols: 6, rows: 4 }, `1\r\n2\r\n3\r\n4${CSI}2;3r${CSI}0;9r${CSI}S`],
    ['左移右移整个滚动区，光标在区外时无效', { cols: 6, rows: 4 }, `abcdef\r\nabcdef\r\nabcdef\r\nabcdef${CSI}2;3r${CSI}2 @`, `${CSI} A`, snapshot, `${at(2, 1)}${CSI}2 @${CSI} A`],
    ['每行都在光标列插入、删除', { cols: 6, rows: 4 }, `abcdef\r\nabcdef\r\nabcdef${CSI}1;2r${at(1, 3)}${CSI}2'}`, snapshot, `${CSI}3'~`]
  ],

  备用屏: [
    ['进出备用屏，内容和光标都还在', everyEvent, 'ab\r\ncd', `${CSI}?1049h`, snapshot, `${at(1, 1)}vim`, snapshot, `${CSI}?1049l`],
    ['47 和 1047 不保存光标', withHistory, `abc${CSI}?47h${at(3, 5)}x${CSI}?47l`, snapshot, `${CSI}?1047h${at(1, 2)}y${CSI}?1047l`],
    ['备用屏没有历史', withHistory, `${lines(4)}${CSI}?1049h${lines(5)}`, snapshot, `${CSI}?1049l`],
    ['进入时用当前背景色铺满', small, `${CSI}41m${CSI}?1049h`],
    ['再次进入是空的', small, `${CSI}?1049habc${CSI}?1049l${CSI}?1049h`],
    ['备用屏里改尺寸，不回流', withHistory, `abcdefgh\r\n${CSI}?1049habcdef`, resize(4, 3), snapshot, resize(8, 3), snapshot, `${CSI}?1049l`],
    ['备用屏里设的滚动区不带到下一次', { cols: 6, rows: 4 }, `${CSI}?1049h${CSI}2;3r${CSI}?1049l${CSI}?1049h${lines(5)}`],
    ['已经在备用屏里再进一次没有反应', everyEvent, `${CSI}?1049h`, `${CSI}?1049h`, `${CSI}?1049l`, `${CSI}?1049l`],
    ['备用屏里清掉历史没有反应', withHistory, `${lines(5)}${CSI}?1049hx${CSI}3J${CSI}?1049l`]
  ],

  擦除: [
    ['擦到行尾、行首、整行', { cols: 6, rows: 4 }, `abcdef\r\nabcdef\r\nabcdef${at(1, 3)}${CSI}K${at(2, 3)}${CSI}1K${at(3, 3)}${CSI}2K`],
    ['擦到屏尾', { cols: 4, rows: 4 }, `aaaa\r\nbbbb\r\ncccc${at(2, 3)}${CSI}J`],
    ['擦到屏首', { cols: 4, rows: 4, scrollback: 5 }, `aaaa\r\nbbbb\r\ncccc${at(2, 3)}${CSI}1J`],
    ['擦整屏不动光标，也不进历史', withHistory, `1\r\n2${CSI}2Jx`],
    ['清掉历史', { ...withHistory, events: true }, lines(6), `${CSI}3J`],
    ['往上翻着时清掉历史', { ...withHistory, events: true }, lines(6), scrollLines(-3), `${CSI}3J`],
    ['擦出来的格子带当前背景色，不带别的样式', small, `abcdef${at(1, 3)}${CSI}1;31;42m${CSI}K`],
    ['擦几格', small, `abcdef${at(1, 2)}${CSI}3X`],
    ['擦到宽字符的一半，整个清掉', { cols: 8, rows: 2 }, `中文字${at(1, 2)}${CSI}3X`],
    ['插入、删除字符', { cols: 8, rows: 2 }, `abcdefgh${at(1, 3)}${CSI}2@`, snapshot, `${CSI}4P`],
    ['插入、删除的数量超过剩下的列数', { cols: 6, rows: 3 }, `abcdef\r\nabcdef${at(1, 3)}${CSI}99@${at(2, 3)}${CSI}99P`],
    ['插入把宽字符挤到只剩前半格', small, `abcd中${at(1, 1)}${CSI}@`],
    ['插入、删除切开宽字符', { cols: 8, rows: 2 }, `中文字x${at(1, 2)}${CSI}@`, snapshot, `${at(1, 4)}${CSI}P`],
    ['受保护的字只有选择性擦除擦不掉', { cols: 8, rows: 2 }, `ab${CSI}1"qcd${CSI}0"qef${at(1, 1)}${CSI}?K`, snapshot, `${CSI}?2J`, snapshot, `${CSI}2K`],
    ['选择性擦除只管给定的范围', { cols: 8, rows: 2 }, `ab${CSI}1"qcd${CSI}0"qefgh${at(1, 5)}${CSI}?1K`],
    ['满屏的 E 盖得掉受保护的字', { cols: 4, rows: 2 }, `${CSI}1"qab${ESC}#8`],
    ['整行擦掉后不再是软折行', small, `abcdefgh${CSI}2K`],
    ['从行首擦起也不再是软折行，从别处擦起仍然是', { cols: 4, rows: 4 }, `abcdefghijkl${at(2, 1)}${CSI}K${at(3, 2)}${CSI}K`],
    ['有历史时擦到屏首，改到的是历史里那一行的软折行标记', { cols: 4, rows: 3, scrollback: 5 }, `abcdefghijkl\r\n1\r\n2\r\n3${at(1, 4)}${CSI}1J`]
  ],

  样式: [
    ['各种标志，逐个打开', { cols: 12, rows: 2 }, [1, 2, 3, 4, 5, 7, 8, 9, 21, 53].map((n) => `${CSI}0;${n}mx`).join('')],
    ['各种标志，逐个关掉', { cols: 12, rows: 2 }, [22, 23, 24, 25, 27, 28, 29, 55].map((n) => `${CSI}1;2;3;4;5;7;8;9;53;${n}mx`).join('')],
    ['16 色、亮色、256 色、真彩色', { cols: 12, rows: 2 }, `${CSI}31;42ma${CSI}91;102mb${CSI}38;5;200;48;5;17mc${CSI}38;2;1;2;3;48;2;4;5;6md${CSI}39me${CSI}49mf`],
    ['冒号写法', { cols: 12, rows: 2 }, `${CSI}38:5:200ma${CSI}38:2:1:2:3mb${CSI}38:2::7:8:9mc${CSI}48:2::7:8:9;1md${CSI}38;2:1:2:3me`],
    ['参数不全的颜色', { cols: 12, rows: 2 }, `${CSI}38;5ma${CSI}38;2;1mb${CSI}38mc${CSI}38;2;1;;3md${CSI}38;5;1;4me`],
    ['冒号写法参数不全、多出来、混着分号', { cols: 40, rows: 2 }, ['38:2', '38:2:1', '38:2:1:2', '38:2::1:2', '38:2::1::3', '38:2:9:1:2:3:4:5', '38:5', '38:5:', '38:5:7:8', '38:3:1', '38;2:1', '38;2;1:2:3', '38;5:7', '38:;1',
      '1;38;2;7;8;9', '1;48:5:3;4', '4;58:2::7:8:9', '4;58;2;7;8', '4;58:5:3'].map((n) => `${CSI}0;${n}mx`).join('')],
    ['颜色值超范围，取低 8 位', { cols: 12, rows: 2 }, `${CSI}38;5;257ma${CSI}38;2;256;257;511mb`],
    ['下划线样式', { cols: 12, rows: 2 }, ['4', '4:0', '4:1', '4:2', '4:3', '4:4', '4:5', '4:6', '4:'].map((n) => `${CSI}0;${n}mx`).join('')],
    ['下划线颜色', { cols: 12, rows: 2 }, `${CSI}4;58;5;9ma${CSI}58;2;1;2;3mb${CSI}58:2::1:2:3mc${CSI}59md${CSI}24me`],
    ['只设下划线颜色不设样式，存不进格子', small, `${CSI}58;5;9ma${CSI}4mb`],
    ['下划线颜色没设时跟前景色走', small, `${CSI}31;4ma${CSI}4:3mb${CSI}38;2;1;2;3mc`],
    ['不带参数等于全部复位', small, `${CSI}1;31;44mab${CSI}mc`]
  ],

  链接: [
    ['开始、结束', { cols: 12, rows: 2 }, `a${link('http://a')}bc${link('')}d`],
    ['没有 id 的，同一地址也算两条', { cols: 12, rows: 2 }, `${link('http://a')}a${link('http://a')}b`],
    ['id 相同、地址相同才算同一条', { cols: 12, rows: 2 }, `${link('http://a', 'id=1')}a${link('http://b', 'id=1')}b${link('http://a', 'id=1')}c${link('http://a', 'x=y:id=1')}d`],
    ['地址里可以有分号', { cols: 12, rows: 2 }, `${link('http://a/?b;c;d')}a`],
    ['复位样式不影响链接', { cols: 12, rows: 2 }, `${link('http://a')}${CSI}1ma${CSI}0mb`],
    ['链接的下划线固定是虚线，盖过自己设的样式', { cols: 12, rows: 2 }, `${CSI}4:3m${link('http://a')}a${link('')}b`],
    ['折行后还是同一条', small, `${link('http://a')}abcdefgh${link('')}`],
    ['所在的行全没了就销号', { cols: 6, rows: 2, scrollback: 1 }, `${link('http://a')}a\r\nb${link('')}\r\n`, snapshot, '\r\n', snapshot, `\r\n${link('http://b')}c`],
    ['擦掉整屏就销号，只擦一行不销', small, `${link('http://a', 'id=1')}a${link('')}\r${CSI}2K${link('http://a', 'id=1')}b${link('')}`, snapshot, `${CSI}2J\r${link('http://a', 'id=1')}c`],
    ['删掉、插入、重排之后，编号仍跟着自己的行', { cols: 6, rows: 4, scrollback: 2 }, `abcdefgh\r\n${link('http://a', 'id=1')}A${link('')}\r\n${link('http://b', 'id=2')}B${link('')}`,
      resize(4, 4), `${at(1, 1)}${CSI}L${at(3, 1)}${CSI}M`, snapshot, `${at(4, 1)}\r\n\n\n${link('http://a', 'id=1')}a${link('http://b', 'id=2')}b`],
    ['只给参数不给地址，不算结束', { cols: 12, rows: 2 }, `${link('http://a')}a${link('', 'id=1')}b${ESC}]8${ST}c`]
  ],

  应答: [
    ['设备属性', small, `${CSI}c${CSI}0c${CSI}1c${CSI}>c${CSI}>1c${CSI}=c`],
    ['状态和光标位置', small, `${at(2, 3)}${CSI}5n${CSI}6n${CSI}?6n${CSI}?5n`],
    ['写满一行还没折时，报出来的列比列数大', small, `abcdef${CSI}6n`],
    ['私有模式', small, [1, 3, 6, 7, 8, 9, 12, 25, 45, 47, 66, 67, 1000, 1002, 1003, 1004, 1005, 1006, 1015, 1016, 1047, 1048, 1049, 2004, 2026, 5].map((n) => `${CSI}?${n}$p`).join('')],
    ['私有模式，全打开之后', small, `${CSI}?1;6;12;45;66;1003;1004;1006;1049;2004;2026h${CSI}?7;25l`, [1, 6, 7, 12, 25, 45, 47, 66, 1000, 1003, 1004, 1006, 1016, 1049, 2004, 2026].map((n) => `${CSI}?${n}$p`).join('')],
    ['ANSI 模式', small, `${CSI}4;20h${[2, 4, 12, 20, 3].map((n) => `${CSI}${n}$p`).join('')}`],
    ['DECRQSS', small, `${CSI}2;3r${CSI}1"q${CSI}1;31m${['r', 'm', '"q', '"p', ' q', 's', ''].map((q) => `${ESC}P$q${q}${ST}`).join('')}${CSI}?12h${ESC}P$q q${ST}`],
    ['标题和响铃', small, `${ESC}]0;标题${ST}${ESC}]2;a;b\x07${ESC}]1;图标\x07${ESC}]2;\x07\x07`]
  ],

  模式与控制字符: [
    ['开关各种模式', small, `${CSI}?1;45;66;1002;1004;1016;2004;2026h${CSI}4h`, snapshot, `${CSI}?1;45;66;1002;1004;1016;2004;2026l${CSI}4l`],
    ['鼠标模式后设的盖过先设的', small, `${CSI}?1000h${CSI}?1003h`, snapshot, `${CSI}?9h`, snapshot, `${CSI}?1000l`],
    ['光标隐藏和显示', small, `${CSI}?25l`, snapshot, `${CSI}?25h`],
    ['软复位', { cols: 6, rows: 4 }, `${CSI}2;3r${CSI}?1;6;2004h${CSI}?25l${CSI}4h${CSI}1;31m${ESC}(0${at(1, 2)}${ESC}7${CSI}!pq${ESC}8Q`],
    ['LNM：换行带回车', small, `${CSI}20hab\nc${CSI}20l\nd`],
    ['画线字符集', { cols: 10, rows: 3 }, `${ESC}(0lqk${ESC}(Bq${ESC})0\x0ex\x0fx`],
    ['保存的光标带着样式和字符集', { cols: 10, rows: 2 }, `${CSI}31m${ESC}(0a${ESC}7${CSI}32m${ESC}(Bb${ESC}8q`],
    ['制表位：默认每 8 列，可加可删', { cols: 20, rows: 3 }, `\ta\tb\tc\r\n${CSI}1;5H${ESC}H\r${CSI}9G${CSI}g\r\n\tx\ty`],
    ['往前往后跳制表位', { cols: 30, rows: 2 }, `${CSI}2Ia${CSI}Zb${CSI}9Ic${CSI}2Zd`],
    ['退格', small, `ab\b\bc\b\b\bd`],
    ['反向折行：退格能退回上一行', small, `${CSI}?45habcdefg\b\b\bx`],
    ['反向折行：给宽字符让出来的末列一并退过，不是软折行的退不回去', { cols: 4, rows: 4 }, `${CSI}?45habc中\b\b\bx${at(3, 1)}\by`],
    ['重复打印', { cols: 8, rows: 2 }, `ab${CSI}3b中${CSI}b${CSI}m${CSI}5b`],
    ['重复几千次', withHistory, `ab${CSI}9999b`],
    ['关掉自动折行后把宽字符重复几千次', { cols: 3, rows: 1 }, `${CSI}?7la中${CSI}4097b`],
    ['满屏的 E', { cols: 4, rows: 3 }, `ab${CSI}31;44m${ESC}#8`],
    ['光标移动的各种写法', { cols: 9, rows: 5 }, `${CSI}3;4Ha${CSI}2Db${CSI}Ac${CSI}2Bd${CSI}E${CSI}2Ce${CSI}Ff${CSI}8Gg${CSI}2dh${CSI}ei`],
    ['IND 和 NEL', { cols: 6, rows: 3 }, `a${ESC}Db${ESC}Ec\x84d\x85e`]
  ],

  历史: [
    ['超过上限后从头上丢，每丢一行报一次', everyEvent, lines(4), snapshot, lines(4, 5)],
    ['改小历史上限，立即裁掉', everyEvent, lines(8), setScrollback(1), snapshot, lines(2, 9)],
    ['改大历史上限', withHistory, lines(8), setScrollback(6), lines(4, 9)],
    ['历史上限再大也只到 2^32 - 1，用多少占多少内存', { cols: 6, rows: 3, scrollback: 5e9 }, lines(8), snapshot, setScrollback(4), setScrollback(5e9), lines(4, 9)],
    ['没有历史', { cols: 6, rows: 2, scrollback: 0, events: true }, lines(3)],
    ['往上翻着时新输出不带着视口走', { cols: 6, rows: 2, scrollback: 3, events: true }, lines(4), scrollLines(-2), lines(1, 5), snapshot, lines(3, 6), snapshot, scrollLines(99), lines(1, 9)],
    ['清屏保留光标所在行', everyEvent, `${lines(5)}abc`, clear],
    ['没有历史、光标又在第一行时清屏没有反应', everyEvent, `abc\r\ndef${at(1, 2)}`, clear]
  ],

  复位: [
    ['RIS 换掉两个缓冲区', everyEvent, `${lines(6)}${CSI}?1049hx`, `${ESC}cy`],
    ['RIS 不恢复光标显示，也不关 LNM', small, `${CSI}?25l${CSI}20h${CSI}?1;1003;2004h${CSI}4h${CSI}31m${ESC}(0ab${ESC}cab\ncd`],
    ['RIS 之后滚动区、制表位、保存的光标都是初始值', { cols: 20, rows: 4, scrollback: 5 }, `${CSI}2;3r${CSI}3g${at(3, 3)}${ESC}7${ESC}c\ta${ESC}8b${at(4, 1)}\nc`],
    ['从外面复位', everyEvent, `${lines(6)}${CSI}31m`, reset, 'x'],
    ['在备用屏里 RIS，再进去是空的', withHistory, `${CSI}?1049habc${ESC}c${CSI}?1049h`]
  ],

  畸形序列: [
    ['被 CAN / SUB 打断', small, `a${CSI}31\x18b${CSI}31\x1ac${ESC}]2;x\x18d`],
    ['序列中间的控制字符照样执行', small, `a${CSI}3\r1mb`],
    ['参数中间夹了不该有的字节，整条忽略', { cols: 12, rows: 2 }, `a${CSI}3<1mb${CSI}1 2mc${CSI}?1?2hd`],
    ['参数太大，夹到 2^31 - 1', small, `ab${CSI}99999999999Dc${CSI}4294967297Cd`],
    ['参数超过 32 个，多的丢掉', small, `${CSI}${'0;'.repeat(31)}1;31ma`],
    ['子参数超过 32 个，多的丢掉', small, `${CSI}38:2${':1'.repeat(40)};1ma`],
    ['编号不是数字的 OSC', small, `${ESC}]x;y\x07a${ESC}];z\x07b${ESC}]2\x07c`],
    ['OSC 没结束又来了新序列', small, `${ESC}]2;ab${CSI}31mc`],
    ['PM / APC / SOS 整段忽略', small, `a${ESC}^x中${ST}b${ESC}_y\x07${ST}c${ESC}Xz${ST}d`],
    ['8 位的 C1 控制字符', small, `a\x9b31mb\x9d2;t\x9cc\x90$qm\x9cd`],
    ['不认识的序列忽略', small, `a${CSI}1y${CSI}>1;2m${ESC}Z${ESC}(!${ESC}#3b`],
    ['DCS 里的内容不会漏到屏幕上', small, `a${ESC}Pq#0;2~-\x1b\\b${ESC}P1;2|x${ST}c`]
  ],

  自定义处理函数: [
    ['后登记的先调用，返回真就到此为止', { ...small, hooks: true }, `${CSI}1ma${CSI}3mb${CSI}4mc`],
    ['参数的形状', { ...small, hooks: true }, `${CSI}4:3;58::2;;7m${CSI}m${CSI};m`],
    ['窗口操作默认不放行，不会调用', { ...small, hooks: true }, `${CSI}22;0t`],
    ['OSC、DCS、ESC', { ...small, hooks: true }, `${ESC}]7;file:///中文${ST}${ESC}]7${ST}${ESC}P1;2+q5463${ST}${ESC}P+q${ST}${ESC}P:5+q${ST}${ESC}P1:5+q${ST}${ESC}7`],
    ['被打断的 OSC / DCS 不调用', { ...small, hooks: true }, `${ESC}]7;x\x18${ESC}P+qx\x1aa`],
    ['DCS 内容里的 DEL，夹在中间的留下，打头的丢掉', { ...small, hooks: true, dependsOnChunks: true }, `${ESC}P+q\x7fa\x7fb${ST}`],
    ['注销之后轮到先登记的', { ...small, hooks: true }, disposeHook(1), `${CSI}1ma${CSI}3mb`, disposeHook(0), disposeHook(0), `${CSI}3mc`],
    ['回调里又写进来的，排在这次写入后面', { ...small, events: true, echoesTitle: true, dependsOnChunks: true }, `a${ESC}]2;b\x07c${ESC}]2;d\x07\r\ne`]
  ]
};
