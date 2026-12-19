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

typedef _ScopeTotals = ({
  int count,
  int amountMinor,
  List<MapEntry<String, int>> ranked,
});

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

  _ScopeTotals _scopeTotals(dynamic source, {Iterable<String>? keys}) {
    final map = Map<String, dynamic>.from(source as Map? ?? {});
    // The COUNT/AMOUNT sum EVERY key the server returned for this facet, so the
    // card's number always equals the list its tap opens — even for a legacy
    // record whose `status` is a carrier value (e.g. `inTransit`) the internal
    // card would otherwise silently drop. The status VOCABULARY is still explicit
    // for RANKING only, so the internal queue can never *rank* a carrier/dispatch
    // state («تم الإرسال»، «قيد التوصيل»، «مرتجع») and the delivery queue can
    // never rank an internal store status.
    final order = (keys ?? statusLabels.keys).toList();
    var count = 0;
    var amountMinor = 0;
    for (final entry in map.entries) {
      final info = Map<String, dynamic>.from(entry.value as Map? ?? {});
      count += info['count'] as int? ?? 0;
      amountMinor += info['amountMinor'] as int? ?? 0;
    }
    final ranked = <MapEntry<String, int>>[];
    for (final status in order) {
      final info = Map<String, dynamic>.from(map[status] as Map? ?? {});
      final value = info['count'] as int? ?? 0;
      if (value > 0) ranked.add(MapEntry(status, value));
    }
    ranked.sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      if (byCount != 0) return byCount;
      return order.indexOf(a.key).compareTo(order.indexOf(b.key));
    });
    return (count: count, amountMinor: amountMinor, ranked: ranked);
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
    // The delivery card's COUNT is the carrier-confirmed shipment total (the
    // `delivery` facet: deliveryAccepted == true). Its summary ranks the REAL
    // carrier states reported by the delivery company, never the internal store
    // statuses.
    final deliveryStates = _scopeTotals(
      counters['shipping'],
      keys: [for (final s in ShippingStatus.values) s.name],
    );
    // The internal card is the not-yet-accepted queue, ranked by the internal
    // store statuses only.
    final internal = _scopeTotals(
      counters['internal'],
      keys: [for (final s in internalChangeableStatuses) s.name],
    );
    final allDisplay = _scopeTotals(
      counters['display'] ?? counters['all'],
      keys: allStoreDisplayKeys,
    );
    // Three operational queues, each its own scope: the whole store book, the
    // internal (not-yet-accepted) queue, and the accepted delivery queue. The
    // «جميع طلبات المتجر» card IS the store-wide order book, so it is not
    // duplicated by a second card.
    final storeCard = _allCard(all, summary: allDisplay);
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
      summary: deliveryStates,
      labelOf: (key) => ShippingStatus.parse(key)?.label ?? key,
      colorOf: (key) => shippingStatusColor(ShippingStatus.parse(key)),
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

  /// Android reduces the card height after dropping the per-status summary:
  /// a two-line title block, the count and the optional amount. The web keeps
  /// its original metrics.
  static const _cardMinHeight = kIsWeb ? 148.0 : 128.0;
  static const _cardPadding = kIsWeb ? 16.0 : 14.0;
  static const _gapAfterTitle = kIsWeb ? 14.0 : 12.0;
  static const _gapBeforeAmount = kIsWeb ? 7.0 : 6.0;

  /// Android shows the FULL card title (no `...` truncation) on up to two
  /// lines, inside a fixed-height block so every card keeps the same height.
  /// The web keeps its single-line ellipsis so its four-up row never grows.
  Widget _titleBlock(String title) => kIsWeb
      ? Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _cardTitleStyle,
        )
      : SizedBox(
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
  static const _cardSummaryStyle = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w700,
    color: VColors.muted,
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

  Widget _allCard(_ScopeTotals data, {_ScopeTotals? summary}) => _cardShell(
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
        // Android-only simplification: the home cards show the title, the count
        // and the amount only. The per-status breakdown (labels + colour dots)
        // stays available by tapping the card into its status grid, and on the
        // web, which is unchanged.
        // The store card's web summary ranks the ONE derived display vocabulary,
        // so its mini-breakdown can never disagree with the store grid or the
        // orders list. The count above stays the exact store total.
        if (kIsWeb) ...[
          const SizedBox(height: 12),
          _cardSummary(
            summary ?? data,
            labelOf: (key) => displayStatusForKey(key).label,
            colorOf: (key) => displayStatusForKey(key).color,
          ),
        ],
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
    _ScopeTotals? summary,
    String Function(String key)? labelOf,
    Color Function(String key)? colorOf,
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
        // Android-only simplification: no per-status mini-details under the
        // card. The full breakdown is one tap away in the status grid. The web
        // keeps its compact status summary.
        if (kIsWeb) ...[
          const SizedBox(height: 12),
          _cardSummary(summary ?? data, labelOf: labelOf, colorOf: colorOf),
        ],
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

  /// Concise, non-crowded summary for a dashboard card: the two busiest
  /// statuses, or a clear empty note. The full breakdown lives on the status
  /// grid opened by tapping the card. [labelOf]/[colorOf] override the default
  /// internal-status vocabulary so the delivery card can render the carrier
  /// states instead.
  Widget _cardSummary(
    _ScopeTotals data, {
    String Function(String key)? labelOf,
    Color Function(String key)? colorOf,
  }) {
    if (data.ranked.isEmpty) {
      return const Text('لا توجد طلبات في هذا النطاق.', style: _cardMutedStyle);
    }
    final label = labelOf ?? (key) => statusLabels[key] ?? key;
    final color = colorOf ?? (key) => statusColors[key] ?? VColors.brand;
    final top = data.ranked.take(2).toList();
    return Row(
      children: [
        for (final entry in top) ...[
          Container(
            width: 7,
            height: 7,
            margin: const EdgeInsetsDirectional.only(end: 5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color(entry.key),
            ),
          ),
          Flexible(
            child: Text(
              '${label(entry.key)}: ${entry.value}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _cardSummaryStyle,
            ),
          ),
          if (entry != top.last) const SizedBox(width: 10),
        ],
      ],
    );
  }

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
