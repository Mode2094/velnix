# الحسم النهائي: «إلى مدينة» و«المنطقة» في بوابة Click Delivery

**التاريخ:** 2026-12-23 · **المستودع:** `velnix2026/velnix` · **النطاق:** قراءة فقط للبوابة والـAPI + إصلاح خادم من طرف Velnix (بلا إنشاء أو تعديل أي شحنة Click حقيقية، وبلا أي مساس بـ`VNX-000457` أو بالشحنات السبع المحمية).
**الأدلة المنزوعة الأسرار:** `docs/evidence/click-city-area-investigation-20261223.json` · **عقد Click:** `docs/evidence/click-delivery-contract.json` · **فحص البوابة:** `docs/evidence/click-portal-inspection.json`.

---

## 1) الأجوبة المطلوبة مباشرةً

**هل أصبح بإمكان Velnix تعبئة المدينة والمنطقة تلقائيًا في Click؟**
**لا — ليس عبر أي واجهة موثّقة أو مصرّح بها.** لا يوجد حقل مدينة ولا منطقة ولا أكواد مواقع في عقد `setorder`، ولا نقطة نهاية أخرى متاحة. لذلك العمودان يُعبّآن **فقط** يدويًا من قوائم البوابة (`DDLCity`/`DDLArea`).

**إن لا — ما الذي فحصته وما العائق المتبقي؟** (فحص كامل في القسم 2)
العائق: **قيود العقد عند المزع (Vision Soft)**، وليس خطأً من طرف Velnix. الـAPI يقبل حقل موقع **واحدًا** حرّ النص (`Reciver_Address`)؛ Click لا يشتقّ منه مدينة/منطقة.

**هل بقي أي خلل مثبت من طرف Velnix؟**
كانت **ثغرة واحدة مثبتة** (خادم يقبل عنوانًا فارغًا لطلب جديد بينما الواجهة تُلزمه) — **أُصلحت الآن** (القسم 4). لا يوجد أي خلل آخر يُسقط بيانات الموقع: Velnix يرسل المحافظة والمنطقة والعنوان كاملةً داخل `Reciver_Address`.

---

## 2) ما فحصته — كامل الإمكانيات الرسمية والمتاحة

| # | المحور | النتيجة |
|---|---|---|
| 1 | **ملف توثيق المزع** (`clickdelivery api[1] (2).txt`، النصف العربي 2-19 والإنجليزي 23-40) | `setorder` = **12 حقلًا**؛ حقل الموقع الوحيد `Reciver_Address` موصوف «عنوان المستلم شامل المنطقة والمدينة / full address». **لا حقل مدينة/منطقة، ولا أكواد.** |
| 2 | **مجموعة Postman** (`ClickApi.postman_collection.json`، قُرئت كاملة 82 سطرًا) | تحتوي **عنصرين فقط**: `getorder` و`removeorder`. **لا `setorder`، ولا أي مثال استجابة.** |
| 3 | **سطح الـAPI الحيّ (قراءة فقط)** | `POST /Client/setorder` بجسم فارغ ⇒ **400** («لم يتم تعيين مرجع السلسلة…»)؛ وباعتماد فارغ ⇒ **401** («بيانات مستخدم غير صحيحة») ⇒ **setorder يتحقق من الاعتماد**، فأي إرسال حقيقي يُنشئ شحنة ⇒ **لا يمكن اكتشاف حقول غير موثّقة بأمان**. `GET /Client/setorder` ⇒ **405** (POST فقط). `GET /Client/` ⇒ **404** (لا فهرس API). **لا نقطة نهاية جديدة.** |
| 4 | **بوابة Click من جلسة مصرّح بها** | الفحص المسجّل `click-portal-inspection.json` (جلسة المالك، رمز العميل 1603): نموذج الإضافة يلزم `DDLCity` «إلى مدينة» + `DDLArea` «المنطقة» (يُحمّل بعد المدينة) + `Txt_Client_Address` «العنوان». أقسام `Cities/Areas/CodesCities` الإدارية **مخفية عن العميل**. |
| 5 | **محاولة فحص حيّ جديد هذه الجولة** | **غير ممكنة**: لا تبويب/جلسة Click مفتوحة في متصفح المالك، وإعداد «السماح بجافا سكريبت من أحداث Apple» **معطّل** في Chrome (أعاد AppleScript خطأ `-1723`). لم أغيّر إعداد أمان المتصفح. |
| 6 | **أكواد المدن/المناطق أو صيغة عنوان رسمية تدعم التوزيع** | لا توجد في أي مصدر رسمي. قيم القوائم في البوابة هي **رموز postback واجهية** لا أكواد API — **لن نخمّنها**. ولا صيغة عنوان موثّقة تُوزَّع تلقائيًا. |
| 7 | **توثيق عام على الويب** | لا يوجد. **المزع = Vision Soft** (منصة بيضاء تُشغّل Click Delivery و2MA/3M/Tard/Flash Express…). لا موقع توثيق عام. |
| 8 | **`getorder`** | لا يُرجع عنوانًا ولا مدينة ولا منطقة (`Stat_App_Nm, Status_Date, Ord_Status_Note, Ord_Amt_Duo, Ord_Ship_Discount, Ord_Will_Pay_Amt`). |
| 9 | **مسار إرسال Velnix** | `snapshot={...o,id}` في `dispatchOrder` يحمل `city/area/address` كاملةً إلى `sendClickOrder`؛ و`git log -p` يثبت أنه **لم يوجد يومًا** أي حقل `Ord_City/Ord_Area/cityCode/areaCode` ⇒ **لا خطأ من طرفنا يُسقط الموقع.** |

**مقارنة: طلب يدوي ↔ طلب عبر API**

| | طلب يدوي من البوابة | طلب عبر `/Client/setorder` |
|---|---|---|
| المدينة/المنطقة | تُختار من `DDLCity`/`DDLArea` الإلزاميتين ⇒ **تُخزَّن** | **غير موجودة كحقول** ⇒ **فارغة** (مثل `VNX-000457`) |
| العنوان | `Txt_Client_Address` | `Reciver_Address` (نص حرّ واحد) |

---

## 3) لماذا بقيت الخانتان فارغتين في `VNX-000457` (قراءة فقط)

`city=عمان`, `area=البقعة`, `address=""`, `dispatchState=sent`, `clickOrderRef=VNX-000457` ⇒ المُرسَل فعليًا `Reciver_Address="عمان - البقعة"`. أُنشئ **قبل** إلزام العنوان التفصيلي، فحمل موقعًا بلا شارع. وعمودا «إلى مدينة»/«المنطقة» فارغان لأن Click لا يشتقّهما من النص. **لم تُلمس الشحنة.**

---

## 4) الإصلاح من طرف Velnix (ثغرة مثبتة أُغلقت)

**الثغرة:** واجهة الطلب الجديد تُلزم «العنوان التفصيلي»، لكن الخادم (`validateOrderFields`) كان يقبله **اختياريًا**، فيمكن لعميل قديم/مباشر إنشاء طلب جديد بعنوان = «محافظة - منطقة» فقط (بالضبط سيناريو الشكوى).

**الإصلاح (بلا تعطيل الطلبات القديمة):**
- `functions/src/policy.js`: أُضيف خيار `requireAddress` (افتراضيًا `false`).
- `functions/src/index.js`: `createOrder` يمرّر `requireAddress:true`؛ **`updateOrder` لم يُغيَّر** فيبقى تعديل الطلب القديم ممكنًا بلا شارع.
- رسالة الخطأ العربية جاهزة مسبقًا: «العنوان مطلوب ولا يتجاوز 240 حرفًا».
- **لا تغيير** في شكل حمولة الإرسال إلى Click، ولا في منع تكرار الشحنات، ولا في الحالات الداخلية، ولا في كود التاجر.

**اختبارات الانحدار المضافة لمنع الرجوع:** `functions/test/policy.test.js` (إلزام/اختيارية/حد 240) و`functions/test/emulator/workflow.test.js` (`createOrder` يرفض العنوان الفارغ/الفراغي/الأطول من 240 ويخزّن العنوان المُرسَل). ومصفوفة العنوان السابقة (`عمان/البقعة`, كل المحافظات, فروق الرسم, الناقص/المكرر, كود التاجر) باقية في `functions/test/click_delivery.test.js`.

---

## 5) نتائج الاختبارات والنشر

- **وحدات:** `268/268` ✓ (كانت 267، +اختبار الإلزام الجديد).
- **محاكي (كامل):** `348/348` ✓ — يشمل: الإرسال الحقيقي بشبكة مزيّفة يحمل العنوان الكامل، المزامنة، كود التاجر (`Client_Serial = VNX-…`)، منع تكرار الشحنات، وعقد إلزام العنوان الجديد.
- **النشر:** `firebase deploy --only functions --project velnix-6c1a2` ⇒ **Deploy complete**؛ `createOrder(europe-west1)` حُدِّث بنجاح (v2, nodejs22) وتحقّقنا عبر `firebase functions:list` — **بلا إنشاء أو تعديل أي طلب/شحنة إنتاجية**.

---

## 6) رسالة قصيرة جدًا لدعم Click Delivery (المزع: Vision Soft)

> **الموضوع:** هل يقبل `POST /Client/setorder` حقلَي «المدينة» و«المنطقة» (أو أكوادهما)؟
>
> نُرسل شحناتنا بالحقول الـ12 الموثّقة، ويظهر العنوان في عمود «العنوان»، لكن عمودَي **«إلى مدينة»** و**«المنطقة»** يبقيان فارغين (مثال: `Client_Serial=VNX-000457`, `Reciver_Address="عمان - البقعة"`)، مع أنهما إلزاميان في نموذج البوابة (`DDLCity`/`DDLArea`). نرجو:
> 1. إن كان مدعومًا: **أسماء الحقول بالضبط** + النوع + الإلزام + مثال request/response منزوع الأسرار.
> 2. إن بالأكواد: **قوائم أكواد المدن/المناطق الرسمية** (أو تأكيد قبول الأسماء النصية).
> 3. إن غير مدعوم: تأكيد كتابي أن شحنات الـAPI **لا يمكن** تعبئة العمودين، وأن ذلك متاح فقط يدويًا من البوابة.
> 4. إن كانت البوابة تشتقّهما من `Reciver_Address`: **الصيغة/الكتابة المتوقّعة**.
>
> **ما نرسله الآن** (ولا نضيف حقلًا غير موثّق): `Reciver_Address = المحافظة - المنطقة - العنوان التفصيلي`. شكرًا — فريق Velnix.

### English (vendor copy)

> **Subject:** Does `POST /Client/setorder` accept the receiver **city** and **area** as separate fields (or official codes)?
>
> We use your 12 documented fields; the address text shows in the **Address** column, but **To city** and **Area** stay **empty** (e.g. `Client_Serial=VNX-000457`, `Reciver_Address="عمان - البقعة"`), although both are **required** in the portal form (`DDLCity`/`DDLArea`). Please: (1) if supported, the **exact field names/type/required** + a sanitized request/response; (2) if codes are required, the **official city/area code lists** (or confirm plain names are accepted); (3) if unsupported, written confirmation that API-created shipments cannot fill those columns; (4) if the portal derives them from `Reciver_Address`, the **exact expected format**. We currently send only the documented fields, with `Reciver_Address = Governorate - Area - Detailed address`. Thank you — Velnix team.

---

## 7) حدود التحقيق (شفافية)

- **لا** استخدام أي API داخلية غير معتمدة، و**لا** تخمين أكواد، و**لا** إرسال حقل غير موثّق (لو أُضيف حقل مجهول لخاطرنا برفض الطلب أو شحنة غامضة).
- **لا** إنشاء/تعديل أي شحنة Click حقيقية؛ وقيود «المحاكي فقط» باقية.
- **لا** أعلن نجاح تعبئة الخانتين — الدليل يمنع ذلك؛ والبديل المُثبت هو تضمين الموقع كاملًا في «العنوان».
