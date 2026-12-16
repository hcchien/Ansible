import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { score } from '../elix_p2/pilot.mjs';

// Use the validated TG07 counts. Never combine domains or emit a rollout flag.
export function review(counts) {
  const { taste } = score(counts);
  const report = {};
  for (const [domain, { latest, near, coverage, liftPoints, decision }] of Object.entries(taste)) {
    const assigned = latest.assigned + near.assigned;
    const complete = assigned === 60 && !counts.incident;
    const reasons = [];
    if (counts.incident) reasons.push('停止配對並複查隱私、跨域使用及撤銷');
    else if (!complete)
      reasons.push(`時間序缺${30 - latest.assigned}人，相近序缺${30 - near.assigned}人`);
    else {
      if (coverage < 0.4) reasons.push('覆蓋率不足，檢查目錄與共同經驗密度');
      if (liftPoints < 10) reasons.push('幫助率提升不足，複查候選與差異理由');
      if (!reasons.length) reasons.push('人工複核利益揭露、理由理解及未配對者體驗');
    }
    report[domain] = {
      decision,
      reasons,
      latest,
      near,
      coverage: complete ? coverage : null,
      latestHelpful: complete ? latest.passed / latest.assigned : null,
      nearHelpful: complete ? near.passed / near.assigned : null,
      liftPoints: complete ? liftPoints : null,
    };
  }
  return report;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const counts = JSON.parse(readFileSync(process.argv[2], 'utf8'));
    console.log(JSON.stringify(review(counts), null, 2));
  } catch {
    console.error('請提供有效的 TG07 群組計數表，禁止加入個別資料。');
    process.exitCode = 1;
  }
}
