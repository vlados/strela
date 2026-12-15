// Groups crash reports. The app puts a fingerprint of the crash at the end of the title,
// "Crash in <function> [1a2b3c4d]". The first report of a crash collects the later ones.

import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

const fingerprint = (title) => /^Crash in .+ \[([0-9a-f]{8})\]$/.exec(title)?.[1];

export async function group(issue, api) {
  const print = fingerprint(issue.title);
  if (!print) return "not a crash report";

  // Labelled before looking, so that of two reports filed together the later one sees the first.
  await api("POST", `/issues/${issue.number}/labels`, { labels: ["crash"] });

  const earlier = [];
  for (let page = 1; ; page++) {
    const batch = await api("GET", `/issues?labels=crash&state=all&sort=created&direction=asc&per_page=100&page=${page}`);
    earlier.push(...batch.filter((i) => i.number < issue.number && fingerprint(i.title) === print && i.state_reason !== "duplicate"));
    if (batch.length < 100) break;
  }
  if (earlier.length === 0) return "first of its kind";

  const comment = (number, body) => api("POST", `/issues/${number}/comments`, { body });
  const original = earlier.find((i) => i.state === "open");
  if (!original) {
    const last = earlier.at(-1);
    await comment(issue.number, `This crash was reported before in #${last.number}, which is closed. Keeping this one open, because it came back.`);
    return `came back after #${last.number}`;
  }

  // Closed first: if that fails, no comment claims that the report was grouped.
  const closed = { state: "closed", state_reason: "duplicate" };
  await api("PATCH", `/issues/${issue.number}`, { ...closed, duplicate_issue_id: original.id })
    .catch(() => api("PATCH", `/issues/${issue.number}`, closed));
  await comment(original.number, `Happened again: #${issue.number}`);
  await comment(issue.number, `Thank you. This is the same crash as #${original.number}, so it is tracked there. If you know what triggers it, please add it there.`);
  return `same as #${original.number}`;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { GITHUB_API_URL, GITHUB_REPOSITORY, GITHUB_TOKEN, GITHUB_EVENT_PATH } = process.env;
  const { issue } = JSON.parse(readFileSync(GITHUB_EVENT_PATH, "utf8"));
  const result = await group(issue, async (method, path, body) => {
    const response = await fetch(`${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}${path}`, {
      method,
      headers: { authorization: `Bearer ${GITHUB_TOKEN}`, accept: "application/vnd.github+json" },
      body: body && JSON.stringify(body),
    });
    if (!response.ok) throw new Error(`${method} ${path}: ${response.status} ${await response.text()}`);
    return response.json();
  });
  console.log(`#${issue.number}: ${result}`);
}
