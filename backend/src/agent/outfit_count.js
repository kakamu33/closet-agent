'use strict';
const {ServiceError} = require('../shared/service_error');
function outfitCount(message, explicit) {
  if (explicit !== undefined && explicit !== null) {
    if (!Number.isInteger(explicit) || explicit < 1 || explicit > 3) throw new ServiceError(400,'每次可以选择 1～3 套搭配');
    return explicit;
  }
  const matches = [...message.matchAll(/(?<![第\d一二两三四五六七八九十])([一二两三四五六七八九十]|\d+)\s*套/gu)];
  if (matches.length) {
    const token=matches.at(-1)[1];
    const value=({'一':1,'二':2,'两':2,'三':3})[token] ?? Number(token);
    if (!Number.isInteger(value) || value < 1 || value > 3) throw new ServiceError(400,'每次最多生成 3 套，请选择 1～3 套搭配');
    return value;
  }
  return /(?:多套|几套)/u.test(message) ? 3 : 1;
}
module.exports = {outfitCount};
