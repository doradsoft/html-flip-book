import { vi } from "vitest";

interface MockFlipBookInstance {
	render: ReturnType<typeof vi.fn>;
	destroy: ReturnType<typeof vi.fn>;
	setDownloadConfig: ReturnType<typeof vi.fn>;
	refreshPageContent: ReturnType<typeof vi.fn>;
	onPageContentPrepared: ReturnType<typeof vi.fn>;
	holdPreparedPageContent: ReturnType<typeof vi.fn>;
	bookElement: HTMLElement | null;
	options: Record<string, unknown>;
	currentPageIndex: number;
}

export const mocked: {
	instances: MockFlipBookInstance[];
	MockFlipBook: new (options: Record<string, unknown>) => MockFlipBookInstance;
} = {
	instances: [],
	MockFlipBook: class {
		render = vi.fn();
		destroy = vi.fn();
		setDownloadConfig = vi.fn();
		refreshPageContent = vi.fn();
		holdPreparedPageContent = vi.fn(() => () => {});
		onPageContentPrepared = vi.fn((ready: () => void) => {
			ready();
			return () => {};
		});
		bookElement: HTMLElement | null = null;
		currentPageIndex = 0;
		options: Record<string, unknown>;

		constructor(options: Record<string, unknown>) {
			this.options = options;
			const turnedLeaves = Array.isArray(options.initialTurnedLeaves)
				? (options.initialTurnedLeaves as number[])
				: [];
			const pagesCount = typeof options.pagesCount === "number" ? options.pagesCount : 0;
			if (turnedLeaves.length > 0 && pagesCount > 0) {
				const firstVisiblePage = Math.max(...turnedLeaves) * 2 + 1;
				this.currentPageIndex =
					firstVisiblePage >= pagesCount ? (Math.ceil(pagesCount / 2) - 1) * 2 : firstVisiblePage;
			}
			mocked.instances.push(this);
		}
	},
};
