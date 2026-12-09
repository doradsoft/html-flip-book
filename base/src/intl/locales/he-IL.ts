/**
 * he-IL locale: RTL, Hebrew translations.
 */
import type { LocaleConfig, TranslationKey } from "../types";

const heIL = {
	align: "right",
	direction: "rtl",
	translations: {
		"toolbarItem.download": "הורדה",
		"toolbarItem.downloadPageRange": "הורד טווח עמודים…",
		"toolbarItem.download.from": "מ",
		"toolbarItem.download.to": "עד",
		"toolbarItem.download.download": "הורד",
		"toolbarItem.download.error": "ההורדה נכשלה — נסו שוב",
		"toolbarItem.download.invalidRange": "טווח לא תקין: ההתחלה אחרי הסיום.",
		"command.downloadEntireBook": "הורד את כל הספר",
		"command.jumpToToc": "תוכן העניינים",
		"command.jumpToFirstPage": "עמוד ראשון",
		"command.jumpToLastPage": "עמוד אחרון",
		"command.jumpToPrevPage": "עמוד קודם",
		"command.jumpToNextPage": "עמוד הבא",
		"command.toggleFullscreen": "מסך מלא",
		"command.toggleFullscreenDesc": "כניסה או יציאה ממסך מלא",
		"command.toggleDebug": "סרגל כלים לדיבוג",
		"command.toggleDebugDesc": "הצג או הסתר סרגל הדיבוג (Ctrl+Alt+D)",
		"toolbarItem.goToPage": "מעבר לעמוד",
		"toolbarItem.selectText": "בחירת טקסט עם העכבר",
		"toolbarItem.selectionLetters": "אב",
		"toolbarItem.enterFullscreen": "כניסה למסך מלא",
		"toolbarItem.exitFullscreen": "יציאה ממסך מלא",
		"toolbarItem.fullscreenUnsupported": "מסך מלא אינו נתמך בדפדפן זה",
	} satisfies Partial<Record<TranslationKey, string>>,
} satisfies LocaleConfig;

export default heIL;
