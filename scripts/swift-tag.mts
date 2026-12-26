import { execFileSync } from "node:child_process";

/** Swift tags live outside the npm v* namespace. Re-running a build must not re-tag its commit. */
export function nextSwiftTag(tags: string[], existing: string[]) {
	const version = /^swift-v0\.1\.(\d+)$/;
	if (existing.some((tag) => version.test(tag))) return undefined;

	let patch = 0;
	for (const tag of tags) {
		const match = version.exec(tag);
		if (match) patch = Math.max(patch, Number(match[1]) + 1);
	}
	return `swift-v0.1.${patch}`;
}

if (import.meta.main) {
	const list = (...args: string[]) =>
		execFileSync("git", ["tag", "--list", ...args, "swift-v*"], { encoding: "utf8" }).split("\n");
	const tag = nextSwiftTag(list(), list("--points-at", "HEAD"));
	if (tag) console.log(tag);
}
