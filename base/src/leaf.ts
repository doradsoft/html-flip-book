import { throttle } from "throttle-debounce";
import type { IntRange } from "type-fest";
import type { BookmarkLeafFrame } from "./bookmark-fold";
import { FlipDirection } from "./flip-direction";
import {
	computePageFold,
	computePageFoldFromPoint,
	constrainPageFoldDestination,
	easePageTurn,
	type PageFold,
	type Point,
} from "./page-fold";

/** Schedule a frame callback; fallback for test envs where requestAnimationFrame is missing. Called at invoke time so test mocks apply. */
function scheduleFrame(cb: (timestamp: number) => void): number {
	return typeof requestAnimationFrame !== "undefined"
		? requestAnimationFrame(cb)
		: (setTimeout(() => cb(performance.now()), 0) as unknown as number);
}

/** Multiplier for shadow intensity (slightly stronger than base) */
const SHADOW_STRENGTH_MULTIPLIER = 1.1;
/** Multiplier for highlight intensity (slightly weaker than base) */
const HIGHLIGHT_STRENGTH_MULTIPLIER = 0.9;

// number between 1 to infinity
export type DegreesPerSecond = IntRange<1, typeof Infinity>;
export type FlipPosition = IntRange<0, 2>;
export const FLIPPED = true;
export const NOT_FLIPPED = false;
export class Leaf {
	/** Read-only companion preparation before any first-frame paper writes. */
	onBeforeFlip: (() => void) | undefined;
	/** Called after the last nested drag/animation lock is released. */
	onAfterFlip: (() => void) | undefined;
	/** Optional companion material renderer; invoked after each page transform is applied. */
	onTransform: ((frame: BookmarkLeafFrame) => void) | undefined;
	private wrappedTransformFrame: BookmarkLeafFrame | undefined;
	private lastTransformWidth = 0;
	private lastTransformHeight = 0;
	private lastTransformPosition = 0;
	private lastTransformFold: PageFold | undefined;
	private lastBackwardPreview = false;
	private currentAnimation: Promise<void> | null = null;
	private targetFlipPosition: FlipPosition | null = null;
	private wrappedFlipPosition: number;
	private hoverShadow = 0;
	/** Ref-count for nested beginFlip/endFlip pairs (drag wrapping animation). */
	private flipRefCount = 0;
	private foldOrigin = 0.75;
	private foldPointer = 0.75;
	private manualNeedsSettlement = false;
	private manualFoldPoint: Point | undefined;
	private paperShading: boolean | undefined;

	setFoldOrigin(normalizedY: number): void {
		this.foldOrigin = Math.max(0, Math.min(1, normalizedY));
		this.foldPointer = this.foldOrigin;
	}

	setFoldPointer(normalizedY: number): void {
		this.foldPointer = Math.max(0, Math.min(1, normalizedY));
	}

	/** Follow a held pointer without queuing animations or reporting a completed turn. */
	setManualPosition(position: number): void {
		this.manualFoldPoint = undefined;
		const previous = this.flipPosition;
		this.updatePosition(position);
		this.manualNeedsSettlement ||= previous !== this.flipPosition;
		this.applyTransform(this.flipPosition);
	}

	/** Track the lifted corner in page coordinates, including movement beyond the page edges. */
	setManualFold(point: Point): void {
		// Vertical sheets flip as a rigid body around the top binding; the fold
		// crease model is horizontal-only, so map the held corner's height to a
		// flip position instead.
		if (this.bookProperties.flipAxis === "vertical") {
			this.setManualPosition(Math.max(0, Math.min(1, 1 - point.y)));
			return;
		}
		const size = this.getPaperSize();
		if (!size) {
			this.setManualPosition(Number.isFinite(point.x) ? (1 - point.x) / 2 : this.flipPosition);
			return;
		}
		const destination = constrainPageFoldDestination(
			size.width,
			size.height,
			{ x: point.x * size.width, y: point.y * size.height },
			this.foldOrigin < 0.5 ? "top" : "bottom",
		);
		this.updateManualFold({
			x: destination.x / size.width,
			y: destination.y / size.height,
		});
	}

	private updateManualFold(point: Point): void {
		const previousPosition = this.flipPosition;
		const previousPoint = this.manualFoldPoint;
		this.updatePosition((1 - point.x) / 2);
		this.manualFoldPoint = this.flipPosition === 0 || this.flipPosition === 1 ? undefined : point;
		this.manualNeedsSettlement ||=
			previousPosition !== this.flipPosition ||
			(previousPoint !== undefined && previousPoint.y !== point.y);
		this.applyTransform(this.flipPosition);
	}

	constructor(
		readonly index: number,
		readonly pages: [HTMLElement, HTMLElement | undefined],
		isFlipped: boolean,
		private readonly bookProperties: {
			isLTR: boolean;
			flipAxis: "horizontal" | "vertical";
			pagesCount: number;
			leavesCount: number;
			pageShadow: boolean;
			snapshotDuringFlip: boolean;
		},
		private readonly onTurned: (direction: FlipDirection) => void,
	) {
		this.wrappedFlipPosition = isFlipped ? 1 : 0;
		// TODO: rethink this
		// if(isFlipped) {
		//   // this.flipToPosition(1);
		// }
	}

	get isTurned(): boolean {
		return this.flipPosition === 1;
	}
	get isTurning(): boolean {
		return this.flipPosition !== 0;
	}
	/**
	 * True while a drag or animation holds this leaf promoted
	 * (a `beginFlip` without its matching `endFlip`).
	 */
	get isFlipping(): boolean {
		return this.flipRefCount > 0;
	}
	get isCover(): boolean {
		return this.isFirst || this.isLast;
	}
	get isFirst(): boolean {
		return this.index === 0;
	}
	get isLast(): boolean {
		return this.index === this.bookProperties.leavesCount - 1;
	}
	set flipPosition(value: number) {
		this.updatePosition(value);
		if (this.flipPosition === 0 || this.flipPosition === 1) {
			this.manualNeedsSettlement = false;
		}
	}
	private updatePosition(value: number): void {
		this.wrappedFlipPosition = Math.max(0, Math.min(1, value)) as FlipPosition;
		if (this.wrappedFlipPosition === 0 || this.wrappedFlipPosition === 1) {
			this.manualFoldPoint = undefined;
		}
	}
	get flipPosition(): number {
		return this.wrappedFlipPosition;
	}

	get transformFrame(): BookmarkLeafFrame | undefined {
		if (this.wrappedTransformFrame) return this.wrappedTransformFrame;
		if (!(this.lastTransformWidth > 0 && this.lastTransformHeight > 0)) return undefined;
		this.wrappedTransformFrame = {
			width: this.lastTransformWidth,
			height: this.lastTransformHeight,
			position: this.lastTransformPosition,
			restingPosition: this.flipPosition,
			isLTR: this.bookProperties.isLTR,
			kind: this.lastTransformFold ? "paper" : "rigid",
			fold: this.lastTransformFold,
			backwardPreview: this.lastBackwardPreview,
			zIndices: [Number(this.pages[0].style.zIndex), Number(this.pages[1]?.style.zIndex ?? 0)],
		};
		return this.wrappedTransformFrame;
	}

	setHoverShadow(progress: number, render = true): void {
		const clamped = Math.max(0, Math.min(1, progress));
		if (this.hoverShadow === clamped) return;
		this.hoverShadow = clamped;
		if (render) this.applyTransform(this.flipPosition);
	}

	/**
	 * Signal that a flip interaction is starting (drag or animation).
	 * Ref-counted: the snapshot class is added on the first call and
	 * removed only when every `beginFlip` has a matching `endFlip`.
	 * This keeps the GPU layer and input lock stable
	 * across the full drag→release→animation cycle.
	 */
	beginFlip(): void {
		this.flipRefCount++;
		if (this.flipRefCount !== 1) return; // already promoted
		this.onBeforeFlip?.();
		this.setFlipPromotion(true);
	}

	private setFlipPromotion(promoted: boolean): void {
		// Prepare the paper's moving clip mask alongside its existing layer.
		// The original content and rigid-cover rendering remain unchanged.
		const willChange = this.getPaperSize() ? "transform, clip-path" : "transform";
		for (const page of this.pages) {
			if (!page) continue;
			page.style.willChange = promoted ? willChange : "";
			if (this.bookProperties.snapshotDuringFlip) {
				page.classList.toggle("page--flipping", promoted);
			}
		}
	}

	/**
	 * Signal that a flip interaction finished (drag or animation).
	 * Only releases the GPU layer when every `beginFlip` is balanced.
	 */
	endFlip(): void {
		const wasFlipping = this.flipRefCount > 0;
		this.flipRefCount = Math.max(0, this.flipRefCount - 1);
		if (this.flipRefCount !== 0) return; // still active
		if (!this.manualFoldPoint || this.flipPosition === 0 || this.flipPosition === 1) {
			this.manualFoldPoint = undefined;
			this.foldOrigin = 0.75;
			this.foldPointer = this.foldOrigin;
		}
		this.setFlipPromotion(false);
		if (wasFlipping) this.onAfterFlip?.();
	}

	/**
	 * Rasterize both halves of a paper fold at nearly zero opacity, then restore
	 * the resting pose. Chromium's Graphite backend compiles several large
	 * pipelines the first time these clip/blend shapes reach the GPU; doing it
	 * during the initial presentation keeps that one-time cost out of the first
	 * user-driven turn. Returns a cancellation callback, or undefined when this
	 * leaf cannot represent the paper-fold rendering path.
	 */
	warmPaperRendering(onFinish?: () => void, report = false): (() => void) | undefined {
		if (this.bookProperties.flipAxis === "vertical" || this.isFlipping) return undefined;
		const size = this.getPaperSize();
		if (!size) return undefined;
		const pages = this.pages.filter((page): page is HTMLElement => page instanceof HTMLElement);
		if (
			pages.some(
				(page) =>
					page.style.getPropertyPriority("opacity") === "important" || page.style.opacity === "0",
			)
		)
			return undefined;

		const originalOpacity = pages.map((page) => ({
			page,
			opacity: page.style.opacity,
			priority: page.style.getPropertyPriority("opacity"),
		}));
		let finished = false;
		let frame = 0;
		const finish = () => {
			if (finished) return;
			finished = true;
			for (const { page, opacity, priority } of originalOpacity) {
				page.style.setProperty("opacity", opacity, priority);
			}
			// Once a real drag/animation owns the leaf it also owns its transform
			// and promotion. The warm pose was invisible, so leaving that path
			// untouched is both correct and avoids a redundant style write.
			if (!this.isFlipping) {
				this.applyTransform(this.flipPosition);
				this.setFlipPromotion(false);
			}
			onFinish?.();
		};
		const step = () => {
			if (finished) return;
			if (this.isFlipping) {
				finish();
				return;
			}
			frame++;
			if (frame === 1) {
				// The first callback happens before the pose's first paint. Keep it
				// unchanged so the compositor actually rasterizes this half.
				scheduleFrame(step);
				return;
			}
			if (frame === 2) {
				this.applyPaperFold(size.width, size.height, 0.8, undefined, false, report);
				scheduleFrame(step);
				return;
			}
			if (frame === 3) {
				// Graphite compilation can drop the first frame carrying the second
				// pose. Keep that pose alive for another produced frame instead of
				// letting its deferred raster work be cancelled with the clones.
				scheduleFrame(step);
				return;
			}
			finish();
		};

		for (const page of pages) page.style.opacity = "0.001";
		this.setFlipPromotion(true);
		this.applyPaperFold(size.width, size.height, 0.2, undefined, false, report);
		scheduleFrame(step);
		return finish;
	}

	async flipToPosition(
		flipPosition: FlipPosition,
		velocity: DegreesPerSecond = 225 as DegreesPerSecond,
	) {
		if (this.currentAnimation) {
			await this.currentAnimation;
		}

		if (this.flipPosition === flipPosition) {
			if (flipPosition === 0 || flipPosition === 1) {
				this.manualFoldPoint = undefined;
				this.applyTransform(flipPosition);
			}
			if (this.manualNeedsSettlement && (flipPosition === 0 || flipPosition === 1)) {
				this.manualNeedsSettlement = false;
				this.onTurned(flipPosition === 1 ? FlipDirection.Forward : FlipDirection.Backward);
			}
			return Promise.resolve();
		}

		if (this.targetFlipPosition === flipPosition) {
			return this.currentAnimation ?? Promise.resolve();
		}

		this.targetFlipPosition = flipPosition;
		// Promote to GPU layer before animation starts for smooth compositing
		this.beginFlip();

		this.currentAnimation = new Promise<void>((resolve) => {
			const currentFlipPosition = this.flipPosition;
			const startingFoldPoint = this.manualFoldPoint && { ...this.manualFoldPoint };
			const targetFoldPoint = {
				x: 1 - 2 * flipPosition,
				y: this.foldOrigin < 0.5 ? 0 : 1,
			};
			const distance = Math.abs(flipPosition - currentFlipPosition);
			const reducedMotion =
				typeof window !== "undefined" &&
				typeof window.matchMedia === "function" &&
				window.matchMedia("(prefers-reduced-motion: reduce)").matches;
			const duration = reducedMotion ? 0 : ((distance * 180) / velocity) * 1000; // duration in milliseconds

			const start = performance.now();
			const step = (timestamp: number) => {
				const elapsed = timestamp - start;

				if (elapsed < 0) {
					scheduleFrame(step);
					return;
				}

				const progress = duration === 0 ? 1 : Math.min(elapsed / duration, 1);
				const easedProgress = easePageTurn(progress);
				const newPosition =
					currentFlipPosition + easedProgress * (flipPosition - currentFlipPosition);
				if (startingFoldPoint) {
					this.manualFoldPoint = {
						x: startingFoldPoint.x + easedProgress * (targetFoldPoint.x - startingFoldPoint.x),
						y: startingFoldPoint.y + easedProgress * (targetFoldPoint.y - startingFoldPoint.y),
					};
					if (progress === 1 && (flipPosition === 0 || flipPosition === 1)) {
						this.manualFoldPoint = undefined;
					}
				}

				// Ensure the new position is within valid bounds [0, 1]
				this.flipPosition = Math.max(0, Math.min(1, newPosition)) as FlipPosition;
				this.applyTransform(newPosition);
				if (progress < 1) {
					scheduleFrame(step);
				} else {
					this.currentAnimation = null;
					this.targetFlipPosition = null;
					this.manualNeedsSettlement = false;
					if (this.flipPosition === 0 || this.flipPosition === 1) {
						this.onTurned(this.flipPosition === 1 ? FlipDirection.Forward : FlipDirection.Backward);
					}
					// Release GPU layer after animation completes
					this.endFlip();
					resolve();
				}
			};

			scheduleFrame(step);
		});

		return this.currentAnimation;
	}

	async efficientFlipToPosition(
		flipPosition: FlipPosition,
		velocity: DegreesPerSecond = 20000 as DegreesPerSecond,
	) {
		return throttle(1, this.flipToPosition.bind(this))(flipPosition, velocity);
	}

	applyTransform(position: number): void {
		const clampedPosition = Math.max(0, Math.min(1, position));
		const { pageShadow } = this.bookProperties;
		const isVertical = this.bookProperties.flipAxis === "vertical";
		const previewPosition =
			clampedPosition === 0
				? this.hoverShadow * 0.22
				: clampedPosition === 1
					? 1 - this.hoverShadow * 0.22
					: clampedPosition;
		const width = Number.parseFloat(this.pages[0].style.width);
		const height = Number.parseFloat(this.pages[0].style.height);
		const paperSize = this.getPaperSize();
		const paperShading = paperSize !== undefined;
		if (this.paperShading !== paperShading) {
			this.paperShading = paperShading;
			for (const page of this.pages) {
				if (page && page.classList.contains("page--paper") !== paperShading)
					page.classList.toggle("page--paper", paperShading);
			}
		}
		if (!isVertical && paperSize && this.manualFoldPoint) {
			const fold = computePageFoldFromPoint(
				width,
				height,
				{ x: this.manualFoldPoint.x * width, y: this.manualFoldPoint.y * height },
				this.foldOrigin < 0.5 ? "top" : "bottom",
			);
			this.manualFoldPoint = { x: fold.destination.x / width, y: fold.destination.y / height };
			this.updatePosition((1 - this.manualFoldPoint.x) / 2);
			if (this.flipPosition > 0 && this.flipPosition < 1) {
				this.applyPaperFold(width, height, this.flipPosition, fold);
				return;
			}
		}
		const usePaperFold = !isVertical && paperSize && previewPosition > 0 && previewPosition < 1;
		if (usePaperFold) {
			this.applyPaperFold(width, height, previewPosition, undefined, clampedPosition === 1);
			return;
		}

		// Only compute shadow values when shadow is enabled — skipping these
		// saves CSS custom-property mutations per page per animation frame.
		let shadowStrength = 0;
		let highlightStrength = 0;
		if (pageShadow) {
			const shadowFromFlip = Math.sin(clampedPosition * Math.PI);
			const shadowProgress = Math.max(shadowFromFlip, this.hoverShadow);
			shadowStrength = Math.min(1, shadowProgress * SHADOW_STRENGTH_MULTIPLIER);
			highlightStrength = Math.min(1, shadowProgress * HIGHLIGHT_STRENGTH_MULTIPLIER);
		}

		this.pages.forEach((page, index) => {
			const isLTR = this.bookProperties.isLTR;
			if (!page) return;
			if (page.classList.contains("page--folded"))
				page.classList.remove("page--folded", "page--angled-back");
			page.style.clipPath = "";
			page.style.removeProperty("--fold-shading");

			const isOdd = (index % 2) + 1 === 1;
			let transform: string;
			let origin: string;
			let edge: string;
			if (isVertical) {
				// Opposing faces of one sheet share the binding in world space.
				// Positive rotation lifts the free edge toward the reader. The
				// reverse uses its bottom edge and faces away until the midpoint;
				// backface-visibility chooses the face without mirroring content.
				const degrees = clampedPosition * 180 - (isOdd ? 0 : 180);
				const translateY = isOdd ? "0px" : "-100%";
				transform = `translateY(${translateY}) rotateX(${degrees}deg)`;
				origin = isOdd ? "top" : "bottom";
				edge = isOdd ? "bottom" : "top";
			} else {
				const degrees = isOdd
					? isLTR
						? clampedPosition > 0.5
							? 180 - clampedPosition * 180
							: -clampedPosition * 180
						: clampedPosition > 0.5
							? -(180 - clampedPosition * 180)
							: clampedPosition * 180
					: isLTR
						? clampedPosition < 0.5
							? -clampedPosition * 180
							: 180 - clampedPosition * 180
						: clampedPosition < 0.5
							? clampedPosition * 180
							: -(180 - clampedPosition * 180);
				const rotateY = `${degrees}deg`;
				const translateX = `${isOdd ? (isLTR ? "100%" : "-100%") : "0px"}`;
				const scaleX = isOdd ? (clampedPosition > 0.5 ? -1 : 1) : clampedPosition < 0.5 ? -1 : 1;
				origin = isOdd ? (isLTR ? "left" : "right") : isLTR ? "right" : "left";
				transform = `translateX(${translateX})rotateY(${rotateY})scaleX(${scaleX})`;
				edge = origin === "left" ? "right" : "left";
			}

			page.style.transform = transform;
			page.style.transformOrigin = origin;
			page.style.zIndex = this.getSurfaceZIndex(page, clampedPosition, index, false);

			if (pageShadow) {
				page.style.setProperty("--inner-shadow-shadow", shadowStrength.toFixed(3));
				page.style.setProperty("--inner-shadow-highlight", highlightStrength.toFixed(3));
				page.style.setProperty("--inner-shadow-edge", edge);
			}
		});
		this.reportTransform(width, height, clampedPosition);
	}

	private reportTransform(
		width: number,
		height: number,
		position: number,
		fold?: PageFold,
		backwardPreview = false,
	): void {
		this.lastTransformWidth = width;
		this.lastTransformHeight = height;
		this.lastTransformPosition = position;
		this.lastTransformFold = fold;
		this.lastBackwardPreview = backwardPreview;
		this.wrappedTransformFrame = undefined;
		if (this.onTransform) {
			const frame = this.transformFrame;
			if (frame) this.onTransform(frame);
		}
	}

	private getPaperSize(): { width: number; height: number } | undefined {
		const width = Number.parseFloat(this.pages[0].style.width);
		const height = Number.parseFloat(this.pages[0].style.height);
		if (
			!this.pages[1] ||
			this.pages.some((page) => page?.dataset.isCoverPage === "1") ||
			!Number.isFinite(width) ||
			!Number.isFinite(height) ||
			width <= 0 ||
			height <= 0
		) {
			return undefined;
		}
		return { width, height };
	}

	private getSurfaceZIndex(
		page: HTMLElement,
		position: number,
		side: number,
		folded: boolean,
	): string {
		if (position === 0 || position === 1) {
			return `${
				position === 1
					? page.dataset.pageIndex
					: this.bookProperties.pagesCount - Number(page.dataset.pageIndex)
			}`;
		}
		// All moving leaves share a stack above the flat pages, including rigid boards.
		// Leaf order reverses across the spine; rigid faces also swap their visible side.
		const beforeSpine = position < 0.5;
		const leafOrder = beforeSpine ? -this.index * 2 : this.index * 2;
		const faceOrder = folded || !beforeSpine ? side : 1 - side;
		return `${this.bookProperties.pagesCount * 2 + leafOrder + faceOrder}`;
	}

	private applyPaperFold(
		width: number,
		height: number,
		position: number,
		manualFold?: PageFold,
		backwardPreview = false,
		report = true,
	): void {
		const fold =
			manualFold ??
			computePageFold(
				width,
				height,
				backwardPreview ? 1 - position : position,
				this.foldOrigin < 0.5 ? "top" : "bottom",
				this.foldPointer - this.foldOrigin,
			);
		const [a, b, c, d, tx, ty] = fold.reflection;
		// A resting back face curls from its own outer corner, with its body stationary.
		const isLTR = backwardPreview ? !this.bookProperties.isLTR : this.bookProperties.isLTR;
		const offsetX = backwardPreview ? 0 : isLTR ? width : -width;
		for (let side = 0; side < this.pages.length; side++) {
			const page = this.pages[side];
			if (!page) continue;
			const front = side === (backwardPreview ? 1 : 0);
			const mirror = front ? !isLTR : isLTR;
			const polygon = (front ? fold.front : fold.folded).map((point) => ({
				x: mirror ? width - point.x : point.x,
				y: point.y,
			}));
			// Consumers can isolate this already rotated content without matching
			// the animated style attribute or changing straight-face rasterization.
			const angledBack = !front && b !== 0;
			if (!page.classList.contains("page--folded")) {
				if (angledBack) page.classList.add("page--folded", "page--angled-back");
				else page.classList.add("page--folded");
			} else if (page.classList.contains("page--angled-back") !== angledBack)
				page.classList.toggle("page--angled-back", angledBack);
			const style = page.style;
			// Keep stable paper properties untouched while its clip and crease move.
			// Rewriting the origin, stationary face or stack order creates needless
			// style-attribute mutations throughout every drag and animation frame.
			if (style.transformOrigin !== "0px 0px") style.transformOrigin = "0px 0px";
			const transform = front
				? `translateX(${offsetX}px)`
				: isLTR
					? `matrix(${-a}, ${-b}, ${c}, ${d}, ${offsetX + a * width + tx}, ${b * width + ty})`
					: `matrix(${-a}, ${b}, ${-c}, ${d}, ${offsetX + width - tx}, ${ty})`;
			if (style.transform !== transform) style.transform = transform;
			style.clipPath =
				polygon.length < 3
					? "polygon(0px 0px, 0px 0px, 0px 0px)"
					: `polygon(${polygon.map((point) => `${point.x.toFixed(3)}px ${point.y.toFixed(3)}px`).join(", ")})`;
			const zIndex = this.getSurfaceZIndex(page, position, backwardPreview ? 1 - side : side, true);
			if (style.zIndex !== zIndex) style.zIndex = zIndex;
			if (this.bookProperties.pageShadow) {
				this.applyCreaseShading(
					page,
					width,
					height,
					fold.normal,
					fold.midpoint,
					mirror,
					fold.strength,
					front,
				);
			}
		}
		if (report) this.reportTransform(width, height, position, fold, backwardPreview);
	}

	private applyCreaseShading(
		page: HTMLElement,
		width: number,
		height: number,
		normal: Point,
		midpoint: Point,
		mirror: boolean,
		strength: number,
		front: boolean,
	): void {
		const nx = mirror ? -normal.x : normal.x;
		const mx = mirror ? width - midpoint.x : midpoint.x;
		const span = Math.abs(nx) * width + Math.abs(normal.y) * height;
		const minimum = Math.min(0, nx * width) + Math.min(0, normal.y * height);
		const stop = ((nx * mx + normal.y * midpoint.y - minimum) / span) * 100;
		const angle = (Math.atan2(nx, -normal.y) * 180) / Math.PI;
		const band = Math.min(18, (100 * Math.min(width * 0.12, 48)) / span);
		const opacity = (strength * (front ? 0.24 : 0.3)).toFixed(3);
		page.style.setProperty(
			"--fold-shading",
			front
				? `linear-gradient(${angle}deg, transparent ${stop - band}%, rgba(0,0,0,${opacity}) ${stop}%, transparent ${stop + 0.5}%)`
				: `linear-gradient(${angle}deg, rgba(0,0,0,${opacity}) ${stop}%, rgba(255,255,255,${(strength * 0.35).toFixed(3)}) ${stop + band * 0.3}%, transparent ${stop + band}%)`,
		);
	}
}
