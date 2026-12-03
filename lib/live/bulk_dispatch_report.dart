part of 'live_app.dart';

/// Web-only bulk-dispatch reporting: an honest per-order progress window and a
/// final report that distinguishes a carrier-confirmed success from a definite
/// failure and from a result that still needs review. Nothing here invents a
/// reason or treats an HTTP response as an acceptance — the counters and rows
/// come from the durable per-order results the server returned.

/// Confirmed outcome of one order inside a bulk dispatch.
enum BulkDispatchOutcome { success, failed, needsReview, unknown }

/// Live progress of a running bulk dispatch (shown in the progress window).
class BulkDispatchProgress {
  const BulkDispatchProgress({
    required this.total,
    this.processed = 0,
    this.accepted = 0,
    this.failed = 0,
    this.needsReview = 0,
    this.currentSerial,
    this.finished = false,
  });

  final int total;
  final int processed;
  final int accepted;
  final int failed;
  final int needsReview;

  /// Serial (`VNX-…`) of the order (or first order of the batch) currently being
  /// processed. Null before the first batch starts.
  final String? currentSerial;

  /// Set once the run is over so the window closes itself.
  final bool finished;

  BulkDispatchProgress copyWith({
    int? processed,
    int? accepted,
    int? failed,
    int? needsReview,
    String? currentSerial,
    bool? finished,
  }) => BulkDispatchProgress(
    total: total,
    processed: processed ?? this.processed,
    accepted: accepted ?? this.accepted,
    failed: failed ?? this.failed,
    needsReview: needsReview ?? this.needsReview,
    currentSerial: currentSerial ?? this.currentSerial,
    finished: finished ?? this.finished,
  );
}

/// One row of the final report. Only non-success orders are ever represented
/// here; a confirmed success is counted, never listed as a problem.
class BulkDispatchReportRow {
  const BulkDispatchReportRow({
    required this.orderId,
    required this.orderNumber,
    required this.company,
    required this.outcome,
    required this.reason,
  });

  final String orderId;
  final String orderNumber;
  final String company;
  final BulkDispatchOutcome outcome;
  final String reason;
}

/// Aggregated, honest result of a bulk dispatch.
class BulkDispatchReport {
  const BulkDispatchReport({
    required this.total,
    required this.success,
    required this.failed,
    required this.needsReview,
    this.unknown = 0,
    required this.rows,
    this.operationIds = const [],
    this.interrupted = false,
  });

  final int total;
  final int success;
  final int failed;
  final int needsReview;

  /// Orders whose carrier outcome never reached the client (a lost chunk or a
  /// timeout). They are unknown, not failures and not confirmed successes.
  final int unknown;
  final List<BulkDispatchReportRow> rows;

  /// Durable operation ids («سجل عمليات الإرسال») so the result stays reachable
  /// after the dialog is closed.
  final List<String> operationIds;

  /// True when the run stopped before every batch could be confirmed.
  final bool interrupted;

  /// Every requested order was confirmed created at the carrier. This is about
  /// creation, not Click's later approval.
  bool get allSucceeded =>
      total > 0 &&
      success == total &&
      failed == 0 &&
      needsReview == 0 &&
      unknown == 0 &&
      !interrupted;

  int get notSucceeded => failed + needsReview + unknown;
}

/// Classifies a single server result row. `ok:true` is confirmed creation.
/// A reconciled order is a success even if its durable row was originally
/// uncertain. `currentState == needs_review` is a known review state; any other
/// uncertain/transport/timeout code is UNKNOWN — the outcome never reached us.
BulkDispatchOutcome bulkDispatchOutcome(Map<String, dynamic> r) {
  final state = r['currentState']?.toString() ?? '';
  if (r['ok'] == true || state == 'sent') return BulkDispatchOutcome.success;
  if (state == 'needs_review' || r['dispatchReviewReason'] != null) {
    return BulkDispatchOutcome.needsReview;
  }
  final code = r['code']?.toString() ?? '';
  if (r['uncertain'] == true ||
      code == 'unavailable' ||
      code == 'deadline-exceeded' ||
      code == 'aborted' ||
      code == 'internal' ||
      code == 'cancelled') {
    return BulkDispatchOutcome.unknown;
  }
  return BulkDispatchOutcome.failed;
}

/// Arabic label for a report outcome. «تم اعتمادها» is only used when Click has
/// actually moved the shipment past its approval gate.
String bulkDispatchOutcomeLabel(BulkDispatchOutcome outcome) =>
    switch (outcome) {
      BulkDispatchOutcome.success => 'تم تأكيد الإرسال',
      BulkDispatchOutcome.failed => 'فشل مؤكد',
      BulkDispatchOutcome.needsReview => 'تحتاج مراجعة',
      BulkDispatchOutcome.unknown => 'نتيجة غير معروفة',
    };

/// Explains a confirmed creation without overstating carrier acceptance.
String bulkDispatchSuccessReason(Map<String, dynamic> r) {
  final acceptance = r['clickAcceptanceState']?.toString();
  if (acceptance == 'awaiting_approval') {
    return 'تم إنشاء الشحنة لدى Click — بانتظار الاعتماد';
  }
  if (acceptance == 'accepted') {
    return 'تم اعتماد الشحنة لدى Click';
  }
  if (acceptance == 'unknown') {
    return 'تم إنشاء الشحنة بتأكيد Click — حالتها غير مؤكدة بعد';
  }
  return 'تم الإرسال (مؤكد)';
}

/// Human-readable Arabic reason for a non-success dispatch row.
///
/// Prefers the real server/carrier message; falls back to a known code mapping;
/// and when neither is available shows the honest «تعذر تحديد السبب بدقة» with a
/// diagnostic reference — it NEVER guesses a cause.
String bulkDispatchReason(Map<String, dynamic> r) {
  final code = r['code']?.toString() ?? '';
  final message = (r['message']?.toString() ?? '').trim();
  final uncertain = r['uncertain'] == true;
  // A specific server message is the real reason and always wins (except the
  // two generic auth/existence codes, where our Arabic is clearer).
  if (message.isNotEmpty &&
      code != 'permission-denied' &&
      code != 'not-found') {
    return message;
  }
  final known = switch (code) {
    'permission-denied' => 'لا تملك صلاحية إرسال هذا الطلب',
    'not-found' => 'الطلب غير موجود',
    'failed-precondition' =>
      'الطلب غير مؤهل للإرسال (تحقّق من الشركة والبيانات)',
    'invalid-argument' => 'بيانات الإرسال غير صحيحة',
    'aborted' => 'تغيّر قفل الإرسال أثناء العملية — أعد المحاولة',
    'unavailable' =>
      'لم تصل نتيجة مؤكدة — تعذّر الوصول إلى خدمة الإرسال (النتيجة غير معروفة)',
    'deadline-exceeded' =>
      'لم تصل نتيجة مؤكدة — انتهت مهلة الإرسال (النتيجة غير معروفة)',
    'internal' =>
      'لم تصل نتيجة مؤكدة — خطأ داخلي أثناء الإرسال (النتيجة غير معروفة)',
    _ => '',
  };
  if (known.isNotEmpty) return known;
  final ref = r['id']?.toString() ?? '';
  final diag = code.isEmpty ? ref : '$ref • $code';
  return uncertain
      ? 'لم تصل نتيجة مؤكدة من الشركة — تحقق منها (مرجع: $diag)'
      : 'تعذر تحديد السبب بدقة (مرجع: $diag)';
}

/// Serial (`VNX-…`) of an order from the loaded rows, falling back to the
/// barcode value and then to the document id — never blank.
String _dispatchSerial(Map<String, Map<String, dynamic>> byId, String id) {
  final o = byId[id];
  final number = o?['orderNumber']?.toString().trim() ?? '';
  if (number.isNotEmpty) return number;
  final barcode = o?['barcodeValue']?.toString().trim() ?? '';
  if (barcode.isNotEmpty) return barcode;
  return id.isEmpty ? '—' : 'VNX-$id';
}

/// Delivery-company label for an order, from the loaded row, then the metadata
/// id→name map, then a clear «غير مسندة» — never a bare id.
String _dispatchCompanyLabel(
  Map<String, Map<String, dynamic>> byId,
  String id,
  Map<String, String> companyNames,
) {
  final order = byId[id];
  final companyId = order?['companyId']?.toString();
  final rowCompany = order?['companyName']?.toString().trim() ?? '';
  if (rowCompany.isNotEmpty) return rowCompany;
  if (companyId != null && (companyNames[companyId] ?? '').isNotEmpty) {
    return companyNames[companyId]!;
  }
  if (companyId == null || companyId.isEmpty) return 'غير مسندة';
  return '—';
}

/// Builds one report row per selected order, enriched with the serial and the
/// delivery-company name from the already-loaded rows / metadata. Success rows
/// are included so the operator can see every order's current result; the
/// reason for a success distinguishes creation from Click approval.
List<BulkDispatchReportRow> bulkDispatchRows(
  List<Map<String, dynamic>> results,
  Map<String, Map<String, dynamic>> byId,
  Map<String, String> companyNames,
) {
  final out = <BulkDispatchReportRow>[];
  for (final r in results) {
    final id = r['id']?.toString() ?? '';
    final order = byId[id];
    final enriched = <String, dynamic>{
      ...r,
      // The loaded order is fresher than the durable dispatch row.
      if (order?['dispatchState'] != null)
        'currentState': order!['dispatchState'],
      if (order?['clickAcceptanceState'] != null)
        'clickAcceptanceState': order!['clickAcceptanceState'],
    };
    final outcome = bulkDispatchOutcome(enriched);
    out.add(
      BulkDispatchReportRow(
        orderId: id,
        orderNumber: _dispatchSerial(byId, id),
        company: _dispatchCompanyLabel(byId, id, companyNames),
        outcome: outcome,
        reason: outcome == BulkDispatchOutcome.success
            ? bulkDispatchSuccessReason(enriched)
            : bulkDispatchReason(enriched),
      ),
    );
  }
  return out;
}

/// Arabic one-line summary used by «نسخ التقرير» and the CSV header block.
String bulkReportText(BulkDispatchReport report) {
  final lines = <String>[
    'تقرير إرسال الطلبات إلى شركة التوصيل',
    'الإجمالي: ${report.total}',
    'تم تأكيد الإرسال: ${report.success}',
    'فشل مؤكد: ${report.failed}',
    'تحتاج مراجعة: ${report.needsReview}',
    'نتيجة غير معروفة: ${report.unknown}',
    if (report.interrupted)
      'ملاحظة: توقّف التنفيذ قبل إتمام كل الدفعات؛ لم تُعد المحاولة تلقائيًا لتجنّب تكرار غير مقصود.',
    if (report.operationIds.isNotEmpty)
      'معرّفات العمليات: ${report.operationIds.join('، ')}',
  ];
  for (final r in report.rows) {
    lines.add(
      '${r.orderNumber} | ${r.company} | '
      '${bulkDispatchOutcomeLabel(r.outcome)} | ${r.reason}',
    );
  }
  return lines.join('\n');
}

String _csvCell(String value) {
  final needsQuote =
      value.contains(',') || value.contains('"') || value.contains('\n');
  final escaped = value.replaceAll('"', '""');
  return needsQuote ? '"$escaped"' : escaped;
}

/// UTF-8 CSV (with a BOM so Excel shows the Arabic correctly) for the report.
String bulkReportCsv(BulkDispatchReport report) {
  final rows = <List<String>>[
    ['رقم الطلب', 'شركة التوصيل', 'النتيجة', 'السبب'],
    for (final r in report.rows)
      [r.orderNumber, r.company, bulkDispatchOutcomeLabel(r.outcome), r.reason],
  ];
  final body = rows.map((row) => row.map(_csvCell).join(',')).join('\r\n');
  return '\uFEFF$body\r\n';
}

/// Live progress window shown while a web bulk dispatch is running.
class _BulkDispatchProgressDialog extends StatefulWidget {
  const _BulkDispatchProgressDialog({required this.progress});
  final ValueListenable<BulkDispatchProgress> progress;
  @override
  State<_BulkDispatchProgressDialog> createState() =>
      _BulkDispatchProgressDialogState();
}

class _BulkDispatchProgressDialogState
    extends State<_BulkDispatchProgressDialog> {
  @override
  void initState() {
    super.initState();
    widget.progress.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.progress.removeListener(_onChange);
    super.dispose();
  }

  // The dialog is closed deterministically by the caller once the run is over
  // (see `_runBulkChunked`), so it can never keep a spinner alive behind a
  // result window. This listener only repaints on each progress update.
  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.progress.value;
    final value = p.total == 0 ? 0.0 : (p.processed / p.total).clamp(0.0, 1.0);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('جارٍ الإرسال إلى شركة التوصيل'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(value: value),
              const SizedBox(height: 12),
              Text(
                'تمت معالجة ${p.processed} من ${p.total} طلبًا',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                'تم تأكيد الإرسال: ${p.accepted}  •  '
                'فشل مؤكد: ${p.failed}  •  '
                'تحتاج مراجعة: ${p.needsReview}',
                style: const TextStyle(fontSize: 12, color: VColors.muted),
              ),
              if (p.currentSerial != null) ...[
                const SizedBox(height: 8),
                Text(
                  'قيد المعالجة: ${p.currentSerial}',
                  style: const TextStyle(fontSize: 12, color: VColors.muted),
                ),
              ],
              const SizedBox(height: 8),
              const Text(
                'لا يُحتسب أي طلب مقبولًا إلا بعد تأكيد شركة التوصيل فعليًا.',
                style: TextStyle(fontSize: 11, color: VColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-success window: every selected order was confirmed by the carrier.
class _BulkDispatchSuccessDialog extends StatelessWidget {
  const _BulkDispatchSuccessDialog({required this.report});
  final BulkDispatchReport report;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('تم تأكيد إنشاء جميع الشحنات لدى شركة التوصيل'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'تم تأكيد إنشاء ${report.success} شحنة من أصل ${report.total} طلبًا. '
            'حالة الاعتماد الفعلية تظهر داخل تفاصيل كل طلب.',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          if (report.operationIds.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'معرّفات العمليات: ${report.operationIds.join('، ')}',
              style: const TextStyle(fontSize: 12, color: VColors.muted),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          Clipboard.setData(ClipboardData(text: bulkReportText(report)));
          showSuccess(context, 'تم نسخ التقرير.');
        },
        child: const Text('نسخ التقرير'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('إغلاق'),
      ),
    ],
  );
}

/// Final report window shown when at least one order was not confirmed.
///
/// Public so the widget tests can drive it directly. The Table lists ONLY the
/// non-success orders with their real reason; tapping a row opens that order.
class BulkDispatchReportDialog extends StatefulWidget {
  const BulkDispatchReportDialog({
    super.key,
    required this.report,
    this.onOpenOrder,
    this.onVerifyUncertain,
    this.onRefresh,
  });

  final BulkDispatchReport report;
  final void Function(String id)? onOpenOrder;

  /// Runs the EXISTING safe reconciliation (read-only, never a resend) for the
  /// given ids and returns {'confirmed': [ids], 'review': int}.
  final Future<Map<String, dynamic>> Function(List<String> ids)?
  onVerifyUncertain;

  /// Rebuilds the report from the freshly refreshed orders after reconciliation,
  /// so the window never keeps showing a stale result. Never resends anything.
  final Future<BulkDispatchReport?> Function()? onRefresh;

  @override
  State<BulkDispatchReportDialog> createState() =>
      BulkDispatchReportDialogState();
}

class BulkDispatchReportDialogState extends State<BulkDispatchReportDialog> {
  late BulkDispatchReport _report = widget.report;
  late bool _showFailed = _report.rows.isNotEmpty;
  bool _verifying = false;
  String? _verifyMessage;

  Future<void> _verify() async {
    final verify = widget.onVerifyUncertain;
    if (verify == null || _verifying) return;
    final ids = [
      for (final r in _report.rows)
        if (r.outcome == BulkDispatchOutcome.needsReview ||
            r.outcome == BulkDispatchOutcome.unknown)
          r.orderId,
    ];
    if (ids.isEmpty) return;
    setState(() {
      _verifying = true;
      _verifyMessage = null;
    });
    Map<String, dynamic> result = const {};
    try {
      result = await verify(ids);
    } catch (e) {
      if (mounted) {
        setState(() {
          _verifying = false;
          _verifyMessage = 'تعذر إكمال التحقق: $e';
        });
      }
      return;
    }
    if (!mounted) return;
    BulkDispatchReport? refreshed;
    try {
      refreshed = await widget.onRefresh?.call();
    } catch (_) {
      refreshed = null;
    }
    final confirmed = ((result['confirmed'] as List?) ?? const [])
        .map((e) => e.toString())
        .toSet();
    final review = (result['review'] as num?)?.toInt() ?? 0;
    setState(() {
      _verifying = false;
      if (refreshed != null) {
        _report = refreshed;
        _showFailed = _report.rows.isNotEmpty;
      }
      _verifyMessage = confirmed.isEmpty
          ? 'لم يُعثر على أي شحنة مؤكدة لدى الشركة؛ لا يزال $review طلبًا يحتاج مراجعة. لم يُعَد إرسال أي طلب.'
          : 'تم تأكيد ${confirmed.length} شحنة لدى الشركة، وتبقى $review تحتاج مراجعة. لم يُعَد إرسال أي طلب.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return AlertDialog(
      title: const Text('نتيجة إرسال الطلبات إلى شركة التوصيل'),
      content: SizedBox(
        width: 760,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 16,
                runSpacing: 6,
                children: [
                  _stat('الإجمالي', report.total, VColors.ink),
                  _stat('تم تأكيد الإرسال', report.success, VColors.aqua),
                  _stat('فشل مؤكد', report.failed, VColors.danger),
                  _stat('تحتاج مراجعة', report.needsReview, VColors.warning),
                  if (report.unknown > 0)
                    _stat('غير معروفة', report.unknown, VColors.warning),
                ],
              ),
              if (report.allSucceeded) ...[
                const SizedBox(height: 8),
                Text(
                  'تم تأكيد إنشاء ${report.success} شحنة من أصل ${report.total} طلبًا.',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: VColors.aqua,
                  ),
                ),
              ],
              if (report.interrupted) ...[
                const SizedBox(height: 8),
                const Text(
                  'توقّف التنفيذ قبل إتمام كل الدفعات؛ الأرقام تخص ما نُفّذ فعلاً. '
                  'الطلبات التي أُرسلت ولم تصل نتيجتها «تحتاج مراجعة» ولم يُعَد '
                  'إرسالها تلقائيًا لتجنّب تكرار غير مقصود.',
                  style: TextStyle(fontSize: 12, color: VColors.danger),
                ),
              ],
              if (report.operationIds.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'معرّفات العمليات (يمكن تتبّعها من «سجل عمليات الإرسال»): '
                  '${report.operationIds.join('، ')}',
                  style: const TextStyle(fontSize: 12, color: VColors.muted),
                ),
              ],
              if (_showFailed && report.rows.isNotEmpty) ...[
                const SizedBox(height: 12),
                _table(report),
              ],
              if (_verifyMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _verifyMessage!,
                  style: const TextStyle(fontSize: 12, color: VColors.brand),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (report.rows.isNotEmpty)
          TextButton(
            onPressed: () => setState(() => _showFailed = !_showFailed),
            child: Text(
              _showFailed ? 'إخفاء تفاصيل الطلبات' : 'عرض تفاصيل الطلبات',
            ),
          ),
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: bulkReportText(report)));
            showSuccess(context, 'تم نسخ التقرير.');
          },
          child: const Text('نسخ التقرير'),
        ),
        TextButton(
          onPressed: () {
            downloadTextFile(
              'velnix-dispatch-report.csv',
              bulkReportCsv(report),
            );
            showSuccess(context, 'تم تنزيل التقرير.');
          },
          child: const Text('تنزيل التقرير (CSV)'),
        ),
        if ((report.needsReview > 0 || report.unknown > 0) &&
            widget.onVerifyUncertain != null)
          TextButton(
            onPressed: _verifying ? null : _verify,
            child: _verifying
                ? const Text('جارٍ التحقق…')
                : const Text('التحقق من غير المؤكد'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إغلاق'),
        ),
      ],
    );
  }

  Widget _stat(String label, int value, Color color) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        '$value',
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
      Text(label, style: const TextStyle(fontSize: 12, color: VColors.muted)),
    ],
  );

  Widget _table(BulkDispatchReport report) => Container(
    decoration: BoxDecoration(
      border: Border.all(color: VColors.line),
      borderRadius: BorderRadius.circular(8),
    ),
    clipBehavior: Clip.antiAlias,
    child: Table(
      columnWidths: const {
        0: FlexColumnWidth(2.0),
        1: FlexColumnWidth(2.2),
        2: FlexColumnWidth(1.4),
        3: FlexColumnWidth(4.4),
      },
      border: TableBorder.symmetric(inside: BorderSide(color: VColors.line)),
      children: [
        TableRow(
          decoration: const BoxDecoration(color: Color(0xFFD7E6F7)),
          children: [
            _cell('رقم الطلب', header: true),
            _cell('شركة التوصيل', header: true),
            _cell('النتيجة', header: true),
            _cell('السبب', header: true),
          ],
        ),
        for (final r in report.rows)
          TableRow(
            children: [
              _cell(r.orderNumber, onTap: r.orderId.isEmpty ? null : r.orderId),
              _cell(r.company, onTap: r.orderId.isEmpty ? null : r.orderId),
              _cell(
                bulkDispatchOutcomeLabel(r.outcome),
                color: switch (r.outcome) {
                  BulkDispatchOutcome.success => VColors.aqua,
                  BulkDispatchOutcome.failed => VColors.danger,
                  BulkDispatchOutcome.needsReview => VColors.warning,
                  BulkDispatchOutcome.unknown => VColors.warning,
                },
                onTap: r.orderId.isEmpty ? null : r.orderId,
              ),
              _cell(
                r.reason,
                onTap: r.orderId.isEmpty ? null : r.orderId,
                ltr: true,
              ),
            ],
          ),
      ],
    ),
  );

  Widget _cell(
    String text, {
    bool header = false,
    Color? color,
    String? onTap,
    bool ltr = false,
  }) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Text(
        text,
        textDirection: ltr ? TextDirection.rtl : null,
        style: TextStyle(
          fontSize: 12,
          fontWeight: header ? FontWeight.w800 : FontWeight.w400,
          color: color ?? (header ? VColors.ink : VColors.ink),
        ),
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: () => widget.onOpenOrder?.call(onTap),
      child: content,
    );
  }
}
