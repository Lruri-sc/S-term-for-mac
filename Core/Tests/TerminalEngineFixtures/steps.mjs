// 场景里除了写文字之外的步骤，[种类, 参数…]

export const resize = (cols, rows) => ['resize', cols, rows];
export const setScrollback = (value) => ['scrollback', value];
export const scrollLines = (amount) => ['scrollLines', amount];
export const units = (...codeUnits) => ['units', ...codeUnits];
/** 重复很多遍，算一次写入。展开了写，期望表里就是几百 KB 的一行 */
export const repeated = (text, times) => ['repeated', text, times];
export const disposeHook = (index) => ['disposeHook', index];
export const clear = ['clear'];
export const reset = ['reset'];
export const snapshot = ['snapshot'];
