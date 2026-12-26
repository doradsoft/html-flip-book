import { execFileSync } from "node:child_process";
import { appendFileSync } from "node:fs";

const webBuildInputs = new Set([
	"package.json",
	"bun.lock",
	"bunfig.toml",
	"tsconfig.json",
	"vite.config.ts",
]);

const webChecks = new Set([
	"biome.json",
	"playwright.config.ts",
	"vitest.config.ts",
	"typedoc.json",
	".readthedocs.yaml",
	"docs/package.json",
	"docs/bun.lock",
	".github/workflows/perf.yml",
	".github/workflows/cd.yml",
	".github/workflows/auto-bump-version.yml",
]);

/** Select CI separately from releases. An unknown input merits both suites, but no publication. */
export function planChanges(files: string[]) {
	const plan = { web: false, swift: false, npm: false, pages: false, swift_tag: false };
	for (const file of files) {
		if (webChecks.has(file)) {
			plan.web = true;
			continue;
		}
		// Markdown in the web demo is rendered book content.
		if (/^(docs|badges)\//.test(file) || /^(?:[^/]*|.*\/README)\.md$/i.test(file)) {
			continue;
		}
		if (file === "Package.swift" || file.startsWith("swift/Sources/")) {
			plan.swift = true;
			plan.swift_tag = true;
		} else if (/^(swift\/|\.swift|Package\.resolved$|scripts\/swift-)/.test(file)) {
			plan.swift = true;
		} else if (file.startsWith("react/example/")) {
			plan.web = true;
			plan.pages = true;
		} else if (webBuildInputs.has(file) || /^(base|react|assets)\//.test(file)) {
			plan.web = true;
			if (!file.includes("/__tests__/") && !/\.test\.tsx?$/.test(file)) {
				plan.npm = true;
				plan.pages = true;
			}
		} else if (
			/^(vanilla|e2e|perf)\//.test(file) ||
			/^scripts\/(coverage-|e2e-|merge-coverage|next-version|perf\/|release\.|verify-version)/.test(
				file,
			)
		) {
			plan.web = true;
		} else {
			// Shared workflows, the change detector itself and unfamiliar paths.
			plan.web = true;
			plan.swift = true;
		}
	}
	return plan;
}

export function determineChanges(
	event: string,
	base: string | undefined,
	diff: (base: string) => string = changedPaths,
) {
	// Manual checks and a new branch have no trustworthy publication range.
	if (event === "workflow_dispatch" || !base || /^0+$/.test(base)) {
		return { ...planChanges([]), web: true, swift: true };
	}
	if (!/^[0-9a-f]{40}$/.test(base)) throw new Error("Invalid comparison commit");

	// HEAD is the tested merge for PRs and merge groups, or the tip of the entire push.
	const files = diff(base).split("\0").filter(Boolean);
	return planChanges(files);
}

function changedPaths(base: string) {
	// Report a rename as a deletion and an addition so both platforms see it.
	return execFileSync("git", ["diff", "--name-only", "--no-renames", "-z", base, "HEAD", "--"], {
		encoding: "utf8",
		maxBuffer: 32 * 1024 * 1024,
	});
}

if (import.meta.main) {
	const { GITHUB_EVENT_NAME, BASE_SHA, GITHUB_OUTPUT } = process.env;
	if (!GITHUB_EVENT_NAME || !GITHUB_OUTPUT)
		throw new Error("Expected a GitHub Actions environment");
	const plan = determineChanges(GITHUB_EVENT_NAME, BASE_SHA);
	console.log("Selected checks and publication inputs", plan);
	for (const [key, selected] of Object.entries(plan)) {
		appendFileSync(GITHUB_OUTPUT, `${key}=${selected}\n`);
	}
}
