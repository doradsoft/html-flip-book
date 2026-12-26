import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { determineChanges, planChanges } from "./determine-changes.mts";
import { swiftLcov } from "./swift-coverage.mts";
import { nextSwiftTag } from "./swift-tag.mts";

const none = { web: false, swift: false, npm: false, pages: false, swift_tag: false };
const webChecks = { ...none, web: true };
const swiftChecks = { ...none, swift: true };
const bothChecks = { ...webChecks, swift: true };
const webRelease = { ...webChecks, npm: true, pages: true };
const swiftRelease = { ...swiftChecks, swift_tag: true };
const bothReleases = { ...webRelease, swift: true, swift_tag: true };

test("Swift sources and manifest release only the Swift package", () => {
	for (const file of ["Package.swift", "swift/Sources/FlipBook/Reader.swift"]) {
		assert.deepEqual(planChanges([file, "CHANGELOG.md"]), swiftRelease);
	}
	for (const file of [
		"swift/Tests/FlipBookTests/Reader.swift",
		"scripts/swift-tag.mts",
		".swift-format",
	]) {
		assert.deepEqual(planChanges([file]), swiftChecks);
	}
});

test("Web sources and build inputs update the pair of npm packages and the demo", () => {
	for (const file of [
		"base/src/book.ts",
		"react/src/FlipBook.tsx",
		"react/package.json",
		"assets/icon.svg",
		"package.json",
		"bun.lock",
		"vite.config.ts",
	]) {
		assert.deepEqual(planChanges([file]), webRelease, file);
	}
});

test("The web demo deploys to Pages without publishing packages", () => {
	for (const file of ["react/example/src/index.tsx", "react/example/assets/pages_data/page.md"]) {
		assert.deepEqual(planChanges([file]), { ...webChecks, pages: true });
	}
});

test("Web tests and tooling validate the web packages without distributing them", () => {
	for (const file of [
		"base/src/__tests__/foo.ts",
		"react/src/Box.test.tsx",
		"perf/fixture/a.ts",
		"scripts/perf/scenarios.mts",
		"e2e/flip.spec.ts",
		"typedoc.json",
		".readthedocs.yaml",
		"docs/package.json",
		"docs/bun.lock",
		".github/workflows/perf.yml",
		".github/workflows/cd.yml",
		".github/workflows/auto-bump-version.yml",
	]) {
		assert.deepEqual(planChanges([file]), webChecks, file);
	}
});

test("Shared and unknown changes validate both platforms without triggering a release", () => {
	for (const file of [
		"scripts/determine-changes.mts",
		".github/workflows/ci.yml",
		"future/build.tool",
	]) {
		assert.deepEqual(planChanges([file]), bothChecks);
		assert.deepEqual(planChanges([file, "Package.swift"]), { ...bothChecks, swift_tag: true });
	}
});

test("An empty diff or documentation-only change skips platform jobs", () => {
	assert.deepEqual(planChanges([]), none);
	assert.deepEqual(
		planChanges(["README.md", "docs/guides/page.md", "swift/README.md", "docs/images/a.png"]),
		none,
	);
});

test("PR, merge-group and push compare the supplied base, preserving deletions and both rename paths", () => {
	const sha = "a".repeat(40);
	for (const event of ["pull_request", "merge_group", "push"]) {
		const plan = determineChanges(event, sha, (base) => {
			assert.equal(base, sha);
			return "base/src/old\nfile.ts\0swift/Sources/FlipBook/new.swift\0";
		});
		assert.deepEqual(plan, bothReleases);
		assert.deepEqual(
			determineChanges(event, sha, () => "Package.swift\0"),
			swiftRelease,
		);
		assert.deepEqual(
			determineChanges(event, sha, () => "docs/image\nbase/src/demo.ts\0"),
			none,
		);
	}
});

test("Manual and missing-base events exercise both without publishing, bad comparisons fail", () => {
	assert.deepEqual(determineChanges("workflow_dispatch", "a".repeat(40)), bothChecks);
	assert.deepEqual(determineChanges("push", "0".repeat(40)), bothChecks);
	assert.deepEqual(determineChanges("pull_request", undefined), bothChecks);
	assert.throws(() => determineChanges("push", "--bad"), /Invalid comparison/);
	assert.throws(
		() =>
			determineChanges("push", "a".repeat(40), () => {
				throw new Error("Missing commit");
			}),
		/Missing commit/,
	);
});

test("Only the routing booleans go to the Actions output file", () => {
	const output = execFileSync("node", ["scripts/determine-changes.mts"], {
		env: { ...process.env, GITHUB_EVENT_NAME: "workflow_dispatch" },
		encoding: "utf8",
		stdio: ["ignore", "pipe", "pipe"],
	});
	assert.equal(output, "web=true\nswift=true\nnpm=false\npages=false\nswift_tag=false\n");
	const ci = readFileSync(".github/workflows/ci.yml", "utf8");
	assert.ok(ci.includes('node scripts/determine-changes.mts >> "$GITHUB_OUTPUT"'));
});

test("Swift tag progression ignores npm, orders patches numerically and tolerates a rerun", () => {
	const web = "v0.0.0-alpha.137";
	assert.equal(nextSwiftTag([web, "swift-v0.1.invalid"], [web]), "swift-v0.1.0");
	const tags = [web, "swift-v0.1.10", "swift-v0.1.9"];
	assert.equal(nextSwiftTag(tags, []), "swift-v0.1.11");
	assert.equal(nextSwiftTag(tags, ["swift-v0.1.9"]), undefined);
});

test("Only the release workflow opens a version bump pull request", () => {
	const bump = readFileSync(".github/workflows/auto-bump-version.yml", "utf8");
	const auto = readFileSync(".github/workflows/auto-create-pr.yml", "utf8");
	assert.ok(bump.includes('BRANCH="codex/bump-version-$NEXT_VERSION"'));
	assert.ok(auto.includes("- codex/bump-version-*"));
});

test("Convert only executable Swift library lines from xccov into relative LCOV", () => {
	const report = [
		"/tmp/app/swift/Sources/FlipBook/Reader.swift:",
		"  1: *",
		"  2: 0",
		"  3: 42 [",
		"  (22, 1, 17)",
		"  ]",
		"/tmp/app/swift/Tests/FlipBookTests/ReaderTest.swift:",
		"  1: 99",
		"/tmp/app/swift/Sources/FlipBook/Book.swift:",
		"  1: 1",
	].join("\n");
	assert.equal(
		swiftLcov(report),
		[
			"SF:swift/Sources/FlipBook/Reader.swift",
			"DA:2,0",
			"DA:3,42",
			"LF:2",
			"LH:1",
			"end_of_record",
			"SF:swift/Sources/FlipBook/Book.swift",
			"DA:1,1",
			"LF:1",
			"LH:1",
			"end_of_record",
			"",
		].join("\n"),
	);
	assert.throws(() => swiftLcov(""), /No executable Swift/);
});

test("Only validated pushes distribute each selected platform, with distinct tag namespaces", () => {
	const ci = readFileSync(".github/workflows/ci.yml", "utf8");
	assert.match(ci, /name: Build\s+if: always\(\)/);
	assert.match(ci, /name: Deploy to GitHub Pages/);
	for (const output of ["npm", "pages", "swift_tag"]) {
		assert.ok(
			ci.includes(`github.event_name == 'push' && needs.changes.outputs.${output} == 'true'`),
		);
	}
	assert.equal(ci.match(/needs\.build\.result == 'success'/g)?.length, 3);
	assert.match(ci, /git tag -a "\$tag" "\$GITHUB_SHA"/);
	assert.match(ci, /target_commitish: \$\{\{ github\.sha \}\}/);
	assert.match(
		readFileSync(".github/workflows/cd.yml", "utf8"),
		/startsWith\(inputs\.tag \|\| github\.event\.release\.tag_name, 'v'\)/,
	);
	assert.match(
		readFileSync(".github/workflows/auto-bump-version.yml", "utf8"),
		/startsWith\(github\.event\.release\.tag_name, 'v'\)/,
	);
});
