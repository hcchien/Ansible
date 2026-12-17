// Offline TC09 aggregate review. Never grants permissions or enables issuance.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const measures = [
  'completedWithin24h',
  'missingSecondWitness',
  'falseBlocks',
  'recovered',
  'understood',
];
const gates = ['TC02', 'TC08', 'A3', 'B2', 'C2', 'D1', 'D2'];
const platform = () => ({
  checks: Object.fromEntries(gates.map((key) => [key, 'untested'])),
  incident: false,
  counts: Object.fromEntries(measures.map((key) => [key, { numerator: 0, denominator: 0 }])),
});
export function blank() {
  return { ios: platform(), android: platform() };
}

function check(ok) {
  if (!ok) throw Error('僅接受逐平台驗收結果與有效的群組計數');
}
function exact(item, shape) {
  check(
    item &&
      typeof item === 'object' &&
      !Array.isArray(item) &&
      Object.keys(item).length === Object.keys(shape).length,
  );
  for (const [key, value] of Object.entries(shape)) {
    check(Object.hasOwn(item, key));
    if (typeof value === 'object') exact(item[key], value);
    else if (typeof value === 'string') check(['untested', 'failed', 'passed'].includes(item[key]));
    else if (typeof value === 'boolean') check(typeof item[key] === 'boolean');
    else check(Number.isSafeInteger(item[key]) && item[key] >= 0);
  }
}
export function review(data) {
  exact(data, blank());
  const halt = Object.values(data).some((p) => p.incident);
  return Object.fromEntries(
    Object.entries(data).map(([os, p]) => {
      const missing = gates.filter((key) => p.checks[key] !== 'passed');
      const rates = {};
      for (const [key, { numerator, denominator }] of Object.entries(p.counts)) {
        check(numerator <= denominator);
        rates[key] = denominator ? numerator / denominator : null;
      }
      const decision = halt
        ? '立即停發並隱藏'
        : missing.length
          ? '不得招募'
          : rates.completedWithin24h === null || rates.understood === null
            ? '待收案'
            : '交人工複核';
      return [os, { decision, missing, rates }];
    }),
  );
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const input = process.argv[2];
  console.log(
    JSON.stringify(
      input === 'blank' ? blank() : review(JSON.parse(readFileSync(input, 'utf8'))),
      null,
      2,
    ),
  );
}
