import { readFileSync } from "node:fs";

/** Convert xccov's archive to Codecov line coverage, excluding tests and external packages. */
export function swiftLcov(archive: string) {
	const records: string[] = [];
	let active = false;
	let found = 0;
	let hit = 0;

	function finish() {
		if (!active) return;
		records.push(`LF:${found}`, `LH:${hit}`, "end_of_record");
		active = false;
		found = 0;
		hit = 0;
	}

	for (const row of archive.split(/\r?\n/)) {
		if (row.endsWith(":")) {
			finish();
			const file = row.match(/(?:^|\/)(swift\/Sources\/.*\.swift):$/);
			if (file) {
				active = true;
				records.push(`SF:${file[1]}`);
			}
		} else if (active) {
			// Ignore '*' (non-executable) and branch subranges beneath a line count.
			const line = row.match(/^\s*(\d+):\s+(\d+)\b/);
			if (!line) continue;
			found++;
			if (Number(line[2]) > 0) hit++;
			records.push(`DA:${line[1]},${line[2]}`);
		}
	}
	finish();
	if (!records.some((row) => row.startsWith("DA:"))) {
		throw new Error("No executable Swift package lines found in xccov output");
	}
	return records.join("\n") + "\n";
}

if (import.meta.main) process.stdout.write(swiftLcov(readFileSync(0, "utf8")));
