# فحص المحاكي (emu-smoke) — إلزامي قبل أي نشر

## ليه
«مفيش كراش» مش دليل إن النسخة بتفتح على شاشة فيها حاجة. الفحص ده بيتركّب الـAPK الموقّع نفسه
على محاكي أندرويد حقيقي (GitHub Actions، الـrunner عنده KVM) وبيطلب **تلات** حاجات مع بعض:

| السطر | الشرط |
|---|---|
| `SMOKE-SHOT-COLORS` | ≥ ٦٠ لون فريد في اللقطة (الشاشة البيضا = ١–٢) |
| `SMOKE-SHOT-AREA` | ≥ ١٥٪ من الشاشة مساحة غير الخلفية (بيمسك شاشة فيها هيدر بس) |
| `SMOKE-APP-TEXT` | ≥ 3 نصوص في الـuiautomator dump، والحزمة = حزمة التطبيق |
| `SMOKE-FOREGROUND` | الـactivity اللي في المقدمة بتاعة حزمتنا |

واحدة تفشل → `SMOKE: NOT VERIFIED`، وده **مش نجاح**.

## الملفات
- `.github/workflows/emu-smoke.yml` — الـworkflow (تشغيل يدوي: `apk_url` · `version` · `apk_sha256` · `api` · `target`).
- `tools/emu_smoke.sh` — الفحص نفسه. بيطلّع `emu-proof.json` في كل حالة (PASS / NOT_VERIFIED / FAIL).
- `tools/png_colors.py` — عدّ الألوان الفريدة في اللقطة (stdlib بس).
- `tools/emu_gate.sh` — بوابة النشر: بترفض لو الإثبات مش PASS، أو بصمته مش بصمة الـAPK، أو النسخة مختلفة، أو أقدم من ٧ أيام.
- `tools/emu_run.sh` — يشغّل الفحص على APK معيّن وينزّل `site/emu-proof.json`.

## المسار الكامل لنشر نسخة
1. `bash tools/release_signed.sh <signing-pass> <keystore-pass> <version>` — بيبني ويوقف عند بوابة المحاكي بـexit 17 لو مفيش إثبات.
2. `bash tools/emu_run.sh site/matgary-<version>.apk <version> <vc> <github-token-file>` — بينشر معاينة مؤقتة للـAPK (مش صفحة التحميل)، بيشغّل الـworkflow، بينزّل الإثبات.
3. `EMU_RESUME=1 bash tools/release_signed.sh <signing-pass> <keystore-pass> <version>` — بيكمّل من البوابة: تاج السورس ثم الرفع ثم التحقق، من غير إعادة بناء (البناء الجديد بيطلع بصمة مختلفة والإثبات بيبقى لملف تاني).

**اللقطة اللي في الأرتيفاكت بتتبص عليها بعينك** — الأداة بتقول إن الشاشة فيها محتوى، مش إن المحتوى صح.

## ملاحظات
- الـAPK مش بيترفع على ريبو عام؛ بيتنشر كمعاينة Cloudflare Pages مؤقتة (`--branch emu-<vc>`) وبس.
- الكراش بيتقاس على عملية التطبيق بس.
- إذن الإشعارات بيتاخد بـ`pm grant` قبل الفتح عشان نافذة الإذن ما تغطّيش الشاشة.
