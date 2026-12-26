import { readFileSync } from "node:fs";

interface SwiftFile {
	path: string;
	lines: { number: string; count: number }[];
}

function sourceFile(header: string): SwiftFile | undefined {
	const path = header.match(/(?:^|\/)(swift\/Sources\/.*\.swift):$/)?.[1];
	return path ? { path, lines: [] } : undefined;
}

/** Capture executable lines only, ignoring '*' markers and branch subranges. */
function swiftFiles(archive: string) {
	const files: SwiftFile[] = [];
	let file: SwiftFile | undefined;
	for (const row of archive.split(/\r?\n/)) {
		if (row.endsWith(":")) {
			file = sourceFile(row);
			if (file) files.push(file);
			continue;
		}
		const line = row.match(/^\s*(\d+):\s+(\d+)\b/);
		if (file && line) file.lines.push({ number: line[1], count: Number(line[2]) });
	}
	return files;
}

/** Convert xccov's archive to Codecov line coverage, excluding tests and external packages. */
export function swiftLcov(archive: string) {
	const files = swiftFiles(archive);
	if (!files.some((file) => file.lines.length > 0)) {
		throw new Error("No executable Swift package lines found in xccov output");
	}

	const records: string[] = [];
	for (const { path, lines } of files) {
		records.push(`SF:${path}`);
		for (const { number, count } of lines) records.push(`DA:${number},${count}`);
		const hit = lines.filter((line) => line.count > 0).length;
		records.push(`LF:${lines.length}`, `LH:${hit}`, "end_of_record");
	}
	return records.join("\n") + "\n";
}

if (import.meta.main) process.stdout.write(swiftLcov(readFileSync(0, "utf8")));
