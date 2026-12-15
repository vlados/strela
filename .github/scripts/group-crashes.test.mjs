import assert from "node:assert/strict";
import test from "node:test";
import { group } from "./group-crashes.mjs";

/** Just enough of the GitHub issues API. */
function repo(...titles) {
  const issues = titles.map((title, i) => ({ id: 1000 + i, number: i + 1, title, state: "open", state_reason: null, labels: [], comments: [] }));
  const api = async (method, path, body) => {
    if (method === "GET") {
      const page = Number(/&page=(\d+)/.exec(path)[1]);
      return issues.filter((i) => i.labels.includes("crash")).slice((page - 1) * 100, page * 100);
    }
    const issue = issues[Number(/^\/issues\/(\d+)/.exec(path)[1]) - 1];
    if (path.endsWith("/labels")) issue.labels.push(...body.labels);
    else if (path.endsWith("/comments")) issue.comments.push(body.body);
    else Object.assign(issue, body);
    return {};
  };
  return { issues, file: (number) => group(issues[number - 1], api) };
}

const crash = (print) => `Crash in Store.refresh() [${print}]`;

test("leaves other issues alone", async () => {
  const { issues, file } = repo("Crash in the settings window");
  await file(1);
  assert.deepEqual([issues[0].labels, issues[0].comments, issues[0].state], [[], [], "open"]);
});

test("collects repeats under the first report", async () => {
  const { issues, file } = repo(crash("aaaaaaaa"), crash("bbbbbbbb"), crash("aaaaaaaa"), crash("aaaaaaaa"));
  for (const n of [1, 2, 3, 4]) await file(n);
  assert.deepEqual(issues.map((i) => i.state), ["open", "open", "closed", "closed"]);
  assert.deepEqual(issues[0].comments, ["Happened again: #3", "Happened again: #4"]);
  assert.equal(issues[1].comments.length, 0);
  assert.equal(issues[3].duplicate_issue_id, issues[0].id);
});

test("keeps a crash that came back after a fix open", async () => {
  const { issues, file } = repo(crash("aaaaaaaa"), crash("aaaaaaaa"), crash("aaaaaaaa"));
  await file(1);
  Object.assign(issues[0], { state: "closed", state_reason: "completed" });
  await file(2);
  await file(3);
  assert.deepEqual(issues.map((i) => i.state), ["closed", "open", "closed"]);
  assert.match(issues[1].comments[0], /#1, which is closed/);
});

test("finds the first report past one page", async () => {
  const { issues, file } = repo(...Array.from({ length: 120 }, (_, i) => crash(String(i).padStart(8, "0"))), crash("00000110"));
  for (const i of issues.slice(0, 120)) i.labels.push("crash");
  assert.equal(await file(121), "same as #111");
});
