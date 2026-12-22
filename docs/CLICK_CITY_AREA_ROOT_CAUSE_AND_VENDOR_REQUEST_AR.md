# VNX-000457 — لماذا تبقى خانة «إلى مدينة» و«المنطقة» فارغتين في بوابة Click؟

**تاريخ التحقيق:** 2026-12-23 · **النطاق:** قراءة فقط (لا إرسال، لا حذف، لا تعديل أي شحنة إنتاجية، لا مساس بـ `VNX-000457` ولا بالشحنات السبع المحمية).
**الدليل الخام المنزوع الأسرار:** `docs/evidence/click-city-area-investigation-20261223.json` · **عقد Click الموثّق:** `docs/evidence/click-delivery-contract.json` · **فحص البوابة:** `docs/evidence/click-portal-inspection.json`.

---

## 1) الجواب المختصر على أسئلتك الستة

1. **هل Velnix يرسل المحافظة والمنطقة صحيحتين الآن؟**
   نعم — لكن **داخل حقل العنوان الوحيد** `Reciver_Address` (بالصيغة `المحافظة - المنطقة - العنوان التفصيلي`). Velnix **لا يرسل** محافظة/منطقة كحقلين منفصلين، لأنه لا يوجد حقلان منفصلان في الـAPI أصلاً.

2. **هل Click API يدعم تعبئة المدينة والمنطقة بشكل منفصل؟**
   **لا، حسب التوثيق الرسمي الوحيد المتوفّر.** عقد `setorder` يضمّ **12 حقلاً فقط**، وحقل الموقع الوحيد هو `Reciver_Address`، وموصوف حرفيًا بأنه **«عنوان المستلم شامل المنطقة والمدينة»** (وبالإنجليزية `full address`). لا يوجد `City` ولا `Area` ولا أكواد مدن/مناطق. و`getorder` لا يُرجع أي حقل عنوان/مدينة/منطقة. ولم نجد أي توثيق أحدث منشور.

3. **لماذا بقيت الخانتان فارغتين في `VNX-000457`؟**
   لأن الـAPI لا يملك حقلَي مدينة/منطقة، فالشحنة المُنشأة عبر الـAPI تُخزّن نص العنوان في «العنوان» فقط، وتبقى «إلى مدينة» و«المنطقة» **فارغتين** (هاتان الخانتان تُعبّآن فقط عند الإدخال اليدوي من قوائم البوابة المنسدلة `DDLCity`/`DDLArea`). وبشكل ثانوي: الطلب `VNX-000457` أُنشئ قبل إلزام «العنوان التفصيلي»، فكان بلا شارع، والمُرسَل فعلاً هو `عمان - البقعة`.

4. **هل يوجد حل كامل من طرفنا؟**
   **لا** بالنسبة لتعبئة الخانتين المنفصلتين — لا يمكن ذلك عبر الـAPI الموثّق. الحل من طرفنا هو ضمان أن `Reciver_Address` يحمل الموقع كاملاً (محافظة + منطقة + عنوان تفصيلي) — وهذا **مُنفَّذ ومُختبر ومُنشَر** في `0.7.3+32`. أما تعبئة «إلى مدينة»/«المنطقة» فتحتاج تأكيدًا/تفعيلًا من Click.

5. **ماذا أُصلح واختُبر؟**
   - الإصلاح (المنشور في `0.7.3+32`): `composeClickAddress` يبني عنوانًا واحدًا نظيفًا بلا تكرار، و«العنوان التفصيلي» صار **إلزاميًا في الطلب الجديد** (يبقى اختياريًا عند تعديل طلب قديم). النتيجة: كل شحنة جديدة تحمل محافظة + منطقة + شارع داخل «العنوان».
   - اختبارات هذه الجولة: 267/267 اختبار وحدات، واختبار المسار الكامل على المحاكي (إرسال حقيقي بشبكة مزيّفة) يثبّت وصول العنوان الكامل، ومصفوفة جديدة تغطي `عمان/البقعة` وكل المحافظات المقبولة وفروق الرسم العربي والعنوان الناقص والمكرر وكود التاجر. **بلا أي تغيير في السلوك أو البيانات.**

6. **ماذا نطلب من دعم Click؟**
   الرسالة الجاهزة في القسم 5 أدناه.

---

## 2) الدليل (لماذا هذا هو السبب الجذري، لا تخمين)

| الدليل | ما يثبته |
|---|---|
| `clickdelivery api[1] (2).txt` (النصف العربي 2-19 والإنجليزي 23-40) | `setorder` = 12 حقلاً؛ `Reciver_Address` = «عنوان المستلم شامل المنطقة والمدينة / full address». **لا حقل مدينة/منطقة.** |
| `ClickApi.postman_collection.json` | يوثّق `getorder` و`removeorder` فقط؛ **`setorder` غير موجود**، ولا يوجد أي مثال استجابة. |
| `git log -p` على `functions/src/click_delivery.js` | **لم يوجد يومًا** أي حقل `Ord_City`/`Ord_Area`/`cityCode`/`areaCode`/`Region` في مسار الإرسال؛ لم يتغيّر إلا نص `Reciver_Address`. (لا يوجد "تراجع" من ربط سابق للمدينة/المنطقة.) |
| `docs/evidence/click-getorder-verified-20261019.json` | استجابة `getorder` = `Stat_App_Nm`, `Status_Date`, `Ord_Status_Note`, `Ord_Amt_Duo`, `Ord_Ship_Discount`, `Ord_Will_Pay_Amt` — **بلا عنوان/مدينة/منطقة**. |
| `docs/evidence/click-portal-inspection.json` | نموذج البوابة فيه `DDLCity` «إلى مدينة» (إلزامي) و`DDLArea` «المنطقة» (إلزامي، يُحمّل بعد اختيار المدينة) و`Txt_Client_Address` «العنوان» — أي أن **البنية موجودة في البوابة** لكن لا مقابل لها في الـAPI. كما أن أقسام `Cities/Areas/CodesCities` **مخفية عن حساب العميل**. |
| fحص إنتاجي قراءة فقط لـ `VNX-000457` | `city=عمان`, `area=البقعة`, `address=""`, `dispatchState=sent`, `clickOrderRef=VNX-000457` ⇒ المُرسَل كان `عمان - البقعة`. |

**الخلاصة:** الخانتان فارغتان لأن **عقد Click يستقبل عنوانًا حرًّا واحدًا فقط**، وليس لأن Velnix يُرسل مدينة/منطقة خطأً أو ينقصه ربط. أدلّة سابقة (`docs/CLICK_DELIVERY_QUESTIONS_AR.md` بند 16) كانت قد طرحت هذا السؤال على Click ولم يُجَب بعد.

---

## 3) مقارنة قوائم المحافظات (للسياق فقط، بلا تخمين أكواد)

- **Velnix يقبل:** عمان، عمّان، إربد، الزرقاء، البلقاء، المفرق، جرش، عجلون، مادبا، الكرك، الطفيلة، معان، العقبة، الأغوار الشمالية، الأغوار الجنوبية.
- **بوابة Click تعرض 17 مدينة:** إربد، البلقاء، جرش، الزرقاء، الطفيلة، عجلون، العقبة، عمان، الكرك، مادبا، معان، المفرق، الأزرق، ألاغوار، الديسة، وادي رم، وادي عربة.
- هذه قيم واجهة (postback) **وليست أكواد API مؤكدة**؛ لذلك **لن نخمّن** أي ربط أكواد. ملاحظة عملية: مُركِّب العنوان عندنا يُطبّع «عمّان» ← «عمان» فيطابق اسم مدينة Click حرفيًا، وهذا مفيد لو قرّرت Click يومًا الاشتقاق من النص.

---

## 4) ما تم / لم يتم (حدود آمنة)

- ✅ أُضيفت اختبارات مصفوفة العنوان (عمان/البقعة، كل المحافظات، فروق الرسم، العنوان الناقص/المكرر، كود التاجر) — بلا أي تغيير سلوكي.
- ✅ بقي منع تكرار الشحنات، والحالات الداخلية، والعدادات، وكود التاجر (`Client_Serial = VNX-000457`) كما هو.
- ❌ لم تُلمس `VNX-000457` ولا أي شحنة إنتاجية (لا تعديل ولا إعادة إرسال).
- ❌ لم نُرسل أي حقل غير موثّق (لو أضفنا حقلاً مجهولاً مثل `Ord_City` لخاطرنا برفض الطلب أو إنشاء شحنة غامضة — لذلك لا نفعل).
- ❌ لم نخمّن أكواد المدن/المناطق.

> ملاحظة أمينة (اختلاف بسيط بين الواجهة والخادم): «العنوان التفصيلي» **إلزامي في واجهة الطلب الجديد** لكن الخادم ما زال يقبله اختياريًا (`validateOrderFields`) ليبقى تعديل الطلبات القديمة ممكنًا. إن أردت **ضمانًا صارمًا** (منع أي عميل قديم من إنشاء طلب بلا شارع) يمكن جعل الشارع إلزاميًا على الخادم للطلبات **الجديدة** فقط — قرار تشغيلي بيدك، لم أنفّذه لأنه يغيّر سلوك الإدخال.

---

## 5) رسالة جاهزة لدعم Click Delivery

> **إلى:** الدعم الفني — Click Delivery
> **الموضوع:** هل يقبل `/Client/setorder` إرسال «المدينة» و«المنطقة» بشكل منفصل (بحقول أو أكواد رسمية)؟
>
> نُرسل شحناتكم عبر نقطة `POST https://admin.clickdelivery.org/Client/setorder` بالحقول الموثّقة لديكم (12 حقلاً). لاحظنا أن شحناتنا تصل ويظهر نص العنوان في عمود «العنوان»، لكن عمودَي **«إلى مدينة»** و**«المنطقة»** يبقيان فارغين، مع أنهما **إلزاميان** عند الإضافة اليدوية من البوابة (`DDLCity` / `DDLArea`). نرجو توضيح ما يلي بدقة:
>
> 1. **هل يدعم `/Client/setorder` تعبئة «المدينة» و«المنطقة» صراحةً؟** إن نعم، أرسلوا **أسماء الحقول بالضبط** ونوعها وإلزامها، ومثال request/response منزوع الأسرار.
> 2. **إن كانت تُقبل بالأكواد:** أرسلوا **قوائم أكواد المدن والمناطق الرسمية** (أو تأكيد قبول الأسماء النصية كما هي).
> 3. **إن لم يكن مدعومًا:** أكّدوا كتابةً أن الشحنات المُنشأة عبر الـAPI **لا يمكن** تعبئة هذين العمودين، وأن تعبئتهما متاحة فقط عند الإدخال اليدوي من البوابة.
> 4. **إن كانت البوابة تشتقّ المدينة/المنطقة تلقائيًا من نص `Reciver_Address`:** ما **الصيغة وطريقة الكتابة** المتوقّعتان (اسم المدينة أولًا؟ فاصل معيّن؟ مطابقة قائمة المدن حرفيًا؟) لنطابقها.
>
> **ما نرسله حاليًا** (للعلم، ونحن لا نضيف أي حقل غير موثّق): `User_Name, User_Pass, Client_Serial, Reciver_Name, Reciver_Phone, Reciver_Address, Ord_Content, Ord_Quantity, Ord_Amt, Ord_Note, Is_Ord_Exchange, Open_Shippment`، حيث `Reciver_Address` = `المحافظة - المنطقة - العنوان التفصيلي`.
>
> شكرًا — فريق Velnix.

### English (portal mirror / vendor copy)

> **Subject:** Does `/Client/setorder` accept the receiver **city** and **area** as separate fields (or official codes)?
>
> We create shipments through your documented `POST https://admin.clickdelivery.org/Client/setorder` (the 12 documented fields). Our shipments arrive and the address text shows in the **Address** column, but the **To city** and **Area** columns stay **empty**, although both are **required** when a shipment is added manually in the portal (`DDLCity` / `DDLArea`). Please clarify precisely:
>
> 1. **Can `/Client/setorder` set «city» and «area» explicitly?** If yes, send the **exact field names**, type, required/optional, and a sanitized request/response sample.
> 2. **If codes are required,** send the **official city/area code lists** (or confirm that the plain name strings are accepted).
> 3. **If it is not supported,** confirm in writing that API-created shipments **cannot** fill those two columns and that they are filler only via the portal UI.
> 4. **If the portal derives city/area from `Reciver_Address`,** what **exact format/wording** does it expect (city name first? a specific separator? exact match to your city list?) so we can match it.
>
> **What we currently send** (we never add an undocumented field): `User_Name, User_Pass, Client_Serial, Reciver_Name, Reciver_Phone, Reciver_Address, Ord_Content, Ord_Quantity, Ord_Amt, Ord_Note, Is_Ord_Exchange, Open_Shippment`, where `Reciver_Address` = `Governorate - Area - Detailed address`.
>
> Thank you — Velnix team.
