import cases from './cases.json' with { type: 'json' };
export { cases };
export const vote = (choice, tier = 2) => ({ choice, tier, accepted: true });
export function fixture({ a, b }, tier = 2, prefix = 'p') {
  const group = ([yes, e, n], side) =>
    Array.from({ length: n }, (_, i) => ({
      key: prefix + side + i,
      tier,
      eligible: true,
      answers: {
        anchor: vote(side, tier),
        s: vote(i < yes ? 'agree' : i < e ? 'disagree' : 'pass', tier),
      },
    }));
  return {
    statements: [
      { id: 'anchor', kind: 'anchor', accepted: true },
      { id: 's', kind: 'ordinary', accepted: true, author_tier: 0 },
    ],
    people: [...group(a, 'agree'), ...group(b, 'disagree')],
  };
}
