#!/usr/bin/env node

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const corpus = JSON.parse(readFileSync(join(root, "app/src/main/assets/corpus.json"), "utf8"));
const answerOrigin = "OpenAI Codex（GPT-5）本任务独立作答";
const expected = [
  ["谏太宗十思疏", "魏征《谏太宗十思疏》以自然之理论治国之道：“欲流之远者，必浚其泉源；__________，__________。”", "思国之安者 必积其德义"],
  ["六国论", "苏洵《六国论》开篇提出观点：“六国破灭，非兵不利，__________，__________。”", "战不善 弊在赂秦"],
  ["归园田居(其一)", "陶渊明回到田园，就是回归本心，所谓“__________，__________。久在樊笼里，复得返自然”。", "户庭无尘杂 虚室有余闲"],
  ["临安春雨初霁", "陆游《临安春雨初霁》颔联从声音角度描写杭州之美：“__________，__________。”", "小楼一夜听春雨 深巷明朝卖杏花"],
];

if (corpus.pieces.length !== 78) throw new Error(`expected 78 pieces, found ${corpus.pieces.length}`);
for (const [title, prompt, answer] of expected) {
  const piece = corpus.pieces.find((candidate) => candidate.title === title);
  const matches = (piece?.questions || []).filter((question) => question.year === 2026);
  if (matches.length !== 1) throw new Error(`expected one 2026 question: ${title}`);
  const [question] = matches;
  if (
    question.q !== prompt
    || question.a !== answer
    || question.answerOrigin !== answerOrigin
  ) throw new Error(`2026 question mismatch: ${title}`);
}
const all2026 = corpus.pieces.flatMap((piece) => piece.questions || []).filter((question) => question.year === 2026);
if (all2026.length !== 4) throw new Error(`expected four 2026 questions, found ${all2026.length}`);
process.stdout.write("verified Android corpus: 78 pieces and four 2026 Beijing questions with Codex attribution\n");
