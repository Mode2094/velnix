part of 'live_app.dart';

/// Index-backed aggregates in the authenticated role scope.
class LiveDashboard extends StatefulWidget {
  const LiveDashboard({
    super.key,
    required this.policy,
    required this.onNavigate,
    this.onOpenBucket,
    this.onOpenStores,
    this.initialFilters = const {},
    this.onFiltersChanged,
  });
  final SessionPolicy policy;
  final void Function(String, String?) onNavigate;
  final void Function(String bucket)? onOpenBucket;
  final VoidCallback? onOpenStores;
  final Map<String, dynamic> initialFilters;
  final ValueChanged<Map<String, dynamic>>? onFiltersChanged;
  @override
  State<LiveDashboard> createState() => _LiveDashboardState();
}

typedef _ScopeTotals = ({int count, int amountMinor});

class _LiveDashboardState extends State<LiveDashboard> {
  late Future<Map<String, dynamic>> request;
  Map<String, dynamic> filters = {};
  @override
  void initState() {
    super.initState();
    filters = Map.of(widget.initialFilters);
    reload();
    // Real-time: a server order/company change re-reads the counters in place,
    // keeping the current filters. No full reload, no second listener.
    SyncService.instance.any.addListener(_onRemoteChange);
  }

  @override
  void dispose() {
    SyncService.instance.any.removeListener(_onRemoteChange);
    super.dispose();
  }

  void _onRemoteChange() {
    if (!mounted) return;
    VelnixGateway.instance.invalidate('dashboard');
    setState(() => reload(fresh: true));
  }

  // The dashboard is a basic-filter surface (date range; company/creator when
  // carried from the orders list). Page/type are list-only dimensions and are
  // never sent here, so the aggregate queries stay on the indexed filter set.
  static const _dashboardKeys = {'from', 'to', 'companyId', 'createdBy'};
  Map<String, dynamic> get _queryFilters => {
    for (final e in filters.entries)
      if (_dashboardKeys.contains(e.key)) e.key: e.value,
  };

  void reload({bool fresh = false}) =>
      request = VelnixGateway.instance.dashboard(_queryFilters, fresh);
  void refresh() {
    setState(() => reload(fresh: true));
  }

  @override
  Widget build(BuildContext context) => AsyncPanel<Map<String, dynamic>>(
    future: request,
    onRetry: refresh,
    loading: _skeleton(),
    builder: (data) {
      final counters = Map<String, dynamic>.from(data['counters'] as Map);
      final partial = data['partial'] == true;
      final all = _scopeTotals(counters['all']);
      return RefreshIndicator(
        onRefresh: () async {
          refresh();
          await request;
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: LiveContent(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'أهلاً، ${widget.policy.name}',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'لوحة متابعة ${widget.policy.roleLabel}',
                          style: const TextStyle(color: VColors.muted),
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: refresh,
                      icon: const Icon(Icons.refresh),
                      label: const Text('تحديث البيانات'),
                    ),
                  ],
                ),
                if (widget.policy.role == 'warehouse')
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: VLivePanel(
                      child: Row(
                        children: [
                          const Icon(
                            Icons.inventory_2_outlined,
                            color: VColors.brand,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'عمل المستودع: راجع الطلبات قيد التجهيز وحدّث حالتها. لا يوجد نظام مخزون ضمن هذه المرحلة.',
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                widget.onNavigate('all', 'preparing'),
                            child: const Text('فتح'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (widget.policy.role == 'dataEntry' ||
                    widget.policy.role == 'sales')
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: VLivePanel(
                      child: Row(
                        children: [
                          const Icon(
                            Icons.assignment_outlined,
                            color: VColors.brand,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              widget.policy.role == 'dataEntry'
                                  ? 'تظهر لك طلباتك التي أدخلتها فقط.'
                                  : 'يمكنك متابعة طلباتك وطلبات فريق إدخال البيانات المرتبط بك.',
                            ),
                          ),
                          TextButton(
                            onPressed: () => widget.onNavigate('all', null),
                            child: const Text('متابعة'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (partial)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: VLivePanel(
                      child: Text(
                        'الأرقام المعروضة تغطي أحدث 1000 طلب فقط. تفعيل العدّادات الدائمة مطلوب قبل الاستخدام واسع النطاق.',
                        style: TextStyle(color: VColors.danger),
                      ),
                    ),
                  ),
                if (all.count == 0)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: VLivePanel(
                      child: Row(
                        children: [
                          Icon(
                            Icons.checklist_rtl_outlined,
                            color: VColors.brand,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'لا توجد طلبات مطابقة للفلاتر الحالية بعد. أنشئ أول طلب ليظهر هنا.',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                VLivePanel(
                  child: OrderFilters(
                    basicOnly: true,
                    initialFilters: filters,
                    onChanged: (value) {
                      filters = value;
                      widget.onFiltersChanged?.call(value);
                      refresh();
                    },
                  ),
                ),
                const SizedBox(height: 22),
                _cards(counters, all),
              ],
            ),
          ),
        ),
      );
    },
  );

  /// The COUNT and AMOUNT sum EVERY key the server returned for this facet, so
  /// the card's number always equals the list its tap opens — even for a legacy
  /// record whose `status` is a carrier value (e.g. `inTransit`) that the
  /// internal vocabulary would otherwise silently drop. No per-status ranking is
  /// kept here: the home cards show the title, the count and the amount only,
  /// and the full breakdown lives on the status grid the card opens.
  _ScopeTotals _scopeTotals(dynamic source) {
    final map = Map<String, dynamic>.from(source as Map? ?? {});
    var count = 0;
    var amountMinor = 0;
    for (final entry in map.entries) {
      final info = Map<String, dynamic>.from(entry.value as Map? ?? {});
      count += info['count'] as int? ?? 0;
      amountMinor += info['amountMinor'] as int? ?? 0;
    }
    return (count: count, amountMinor: amountMinor);
  }

  void _openBucket(String bucket) {
    final handler = widget.onOpenBucket;
    if (handler != null) {
      handler(bucket);
      return;
    }
    // Fallback for embeds without the push handler: keep the filter behaviour.
    widget.onNavigate(bucket, null);
  }

  Widget _cards(Map<String, dynamic> counters, _ScopeTotals all) {
    final delivery = _scopeTotals(counters['delivery']);
    // The internal card is the not-yet-accepted queue.
    final internal = _scopeTotals(counters['internal']);
    // Three operational queues, each its own scope: the whole store book, the
    // internal (not-yet-accepted) queue, and the accepted delivery queue. The
    // «جميع طلبات المتجر» card IS the store-wide order book, so it is not
    // duplicated by a second card. The per-status summary is no longer rendered
    // under any card: the breakdown is one tap away on the status grid.
    final storeCard = _allCard(all);
    final internalCard = _scopeCard(
      title: 'الطلبات الداخلية',
      icon: Icons.inventory_2_outlined,
      data: internal,
      bucket: 'internal',
    );
    final deliveryCard = _scopeCard(
      title: 'طلبات شركة التوصيل',
      icon: Icons.local_shipping_outlined,
      data: delivery,
      bucket: 'delivery',
    );
    final storesCard = _storesCard();
    final cards = [storeCard, internalCard, deliveryCard, storesCard];
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        // Desktop: all four in one consistent row. Tablet: two per row.
        // Mobile: a comfortable two-column grid.
        final columns = width >= 1100
            ? 4
            : width >= 560
            ? 2
            : 2;
        const spacing = 14.0;
        final tileWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final card in cards) SizedBox(width: tileWidth, child: card),
          ],
        );
      },
    );
  }

  // Unified dashboard card typography. Every card shares one scale so the row
  // reads as a set instead of a mix of oversized numbers and titles.
  static const _cardTitleStyle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w800,
    height: 1.25,
    color: VColors.ink,
  );

  /// Every home card is one compact shell on web and Android alike: the icon,
  /// the FULL title, the count and the optional amount. The per-status summary
  /// (labels + colour dots) is gone, so the cards are shorter and never leave an
  /// empty line behind. The full breakdown stays one tap away on the status grid.
  static const _cardMinHeight = 128.0;
  static const _cardPadding = 14.0;
  static const _gapAfterTitle = 12.0;
  static const _gapBeforeAmount = 6.0;

  /// The FULL card title on up to two lines (no `...` truncation), inside a
  /// fixed-height block so every card keeps the same height on web and Android.
  Widget _titleBlock(String title) => SizedBox(
    height: 36,
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: Text(title, maxLines: 2, style: _cardTitleStyle),
    ),
  );
  static const _cardCountStyle = TextStyle(
    fontSize: 26,
    fontWeight: FontWeight.w900,
    height: 1,
    color: VColors.ink,
  );
  static const _cardUnitStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
    color: VColors.muted,
  );
  static const _cardAmountStyle = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w700,
    color: VColors.brand,
  );
  static const _cardMutedStyle = TextStyle(
    fontSize: 11.5,
    color: VColors.muted,
  );

  Widget _storesCard() => _cardShell(
    onTap: widget.onOpenStores ?? () {},
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(
              Icons.storefront_outlined,
              color: VColors.brand,
              size: 19,
            ),
            const SizedBox(width: 7),
            Expanded(child: _titleBlock('المتاجر')),
            const Icon(Icons.chevron_left, color: VColors.muted, size: 18),
          ],
        ),
        const SizedBox(height: _gapAfterTitle),
        const Text('قريبًا...', style: _cardMutedStyle),
      ],
    ),
  );

  Widget _allCard(_ScopeTotals data) => _cardShell(
    onTap: () => _openBucket('all'),
    accent: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(
              Icons.receipt_long_outlined,
              color: VColors.brand,
              size: 19,
            ),
            const SizedBox(width: 7),
            Expanded(child: _titleBlock('جميع طلبات المتجر')),
            const Icon(Icons.chevron_left, color: VColors.muted, size: 18),
          ],
        ),
        const SizedBox(height: _gapAfterTitle),
        _countRow(data.count),
        if (widget.policy.viewAmounts) ...[
          const SizedBox(height: _gapBeforeAmount),
          Text(displayAmount(data.amountMinor / 1000), style: _cardAmountStyle),
        ],
        // The home cards show the title, the count and the amount only. The
        // per-status breakdown (labels + colour dots) is gone on every platform;
        // it stays available by tapping the card into its status grid.
      ],
    ),
  );

  /// A big number plus its unit, shrink-wrapped so a four-digit count never
  /// overflows a narrow phone column.
  Widget _countRow(int count) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text('$count', style: _cardCountStyle),
        ),
      ),
      const Padding(
        padding: EdgeInsetsDirectional.only(start: 6, bottom: 2),
        child: Text('طلب', style: _cardUnitStyle),
      ),
    ],
  );

  Widget _scopeCard({
    required String title,
    required IconData icon,
    required _ScopeTotals data,
    required String bucket,
    VoidCallback? onOpen,
  }) => _cardShell(
    onTap: onOpen ?? () => _openBucket(bucket),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, color: VColors.brand, size: 19),
            const SizedBox(width: 7),
            Expanded(child: _titleBlock(title)),
            const Icon(Icons.chevron_left, color: VColors.muted, size: 18),
          ],
        ),
        const SizedBox(height: _gapAfterTitle),
        _countRow(data.count),
        if (widget.policy.viewAmounts) ...[
          const SizedBox(height: _gapBeforeAmount),
          Text(
            displayAmount(data.amountMinor / 1000),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _cardAmountStyle,
          ),
        ],
        // No per-status mini-details under the card: the full breakdown is one
        // tap away in the status grid.
      ],
    ),
  );

  Widget _cardShell({
    required VoidCallback onTap,
    required Widget child,
    bool accent = false,
  }) => Semantics(
    button: true,
    child: Material(
      color: accent ? VColors.softBlue.withValues(alpha: .45) : Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: accent ? VColors.brand.withValues(alpha: .35) : VColors.line,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(16),
        hoverColor: VColors.softBlue.withValues(alpha: .6),
        focusColor: VColors.softBlue,
        child: Container(
          constraints: const BoxConstraints(minHeight: _cardMinHeight),
          padding: const EdgeInsets.all(_cardPadding),
          child: child,
        ),
      ),
    ),
  );

  Widget _skeleton() => LiveContent(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Container(
          height: 26,
          width: 220,
          alignment: Alignment.centerRight,
          decoration: BoxDecoration(
            color: VColors.line.withValues(alpha: .35),
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        const SizedBox(height: 20),
        for (final height in [160.0, 148.0, 148.0]) ...[
          Container(
            height: height,
            decoration: BoxDecoration(
              color: VColors.line.withValues(alpha: .28),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          const SizedBox(height: 14),
        ],
      ],
    ),
  );
}
