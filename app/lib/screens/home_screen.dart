import 'dart:async';

import 'package:flutter/material.dart';

import '../router.dart';
import '../services/api.dart';
import '../services/permissions.dart';
import '../services/prefs.dart';
import '../services/push.dart';
import '../theme.dart';
import '../widgets/ring_card.dart';
import '../widgets/status_card.dart';

/// Greeting, status card and ring history (FR-48, FR-49, FR-53, design §5.9).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _pageSize = 20;

  final _status = SetupStatus(AlertMode.alarm);
  StreamSubscription<PushEvent>? _pushSub;
  String _name = '';
  List<Ring> _rings = const [];
  String? _cursor;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPrefs();
    _refresh();
    // FR-49: refresh on any ring or ack push.
    _pushSub = pushEvents.listen((_) => _refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pushSub?.cancel();
    _status.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _loadPrefs() async {
    final name = await prefs.name();
    final mode = await prefs.mode();
    if (!mounted) return;
    setState(() => _name = name);
    _status.mode = mode;
  }

  Future<void> _refresh() async {
    try {
      final page = await api.getRings(limit: _pageSize);
      if (!mounted) return;
      setState(() {
        _rings = page.items;
        _cursor = page.nextCursor;
        _error = null;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.statusCode == null ? "Can't reach Silent Ring. Check the internet connection." : '$e';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _cursor;
    if (cursor == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await api.getRings(limit: _pageSize, cursor: cursor);
      if (!mounted) return;
      setState(() {
        _rings = [..._rings, ...page.items];
        _cursor = page.nextCursor;
      });
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _openSettings() async {
    await Navigator.pushNamed(context, Routes.settings);
    if (!mounted) return;
    await _loadPrefs();
    await _status.refresh();
  }

  void _fix(CheckItem item) {
    // Sleeping apps needs the instructions dialog, which lives in the settings checklist.
    if (item.id == CheckId.sleepingApps) {
      _openSettings();
    } else {
      _status.fix(item.id);
    }
  }

  static String _greeting(DateTime now) {
    final h = now.hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => Future.wait([_refresh(), _status.refresh()]),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_greeting(now)}${_name.isEmpty ? '' : ', $_name'} ${now.hour < 17 ? '☀' : '🌙'}',
                      style: AppText.title.copyWith(fontSize: 21),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Settings',
                    iconSize: 28,
                    onPressed: _openSettings,
                    icon: const Icon(Icons.settings_outlined),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ListenableBuilder(
                listenable: _status,
                builder: (context, _) =>
                    _status.loaded ? StatusCard(missing: _status.missing, onFix: _fix) : const SizedBox(height: 96),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
                child: Text('Recent visitors', style: AppText.itemTitle.copyWith(fontWeight: FontWeight.w900)),
              ),
              ..._history(now),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _history(DateTime now) {
    if (_loading) {
      return const [Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))];
    }
    if (_error != null && _rings.isEmpty) {
      return [
        _InfoCard(
          text: _error!,
          action: TextButton(onPressed: _refresh, child: const Text('Try again')),
        ),
      ];
    }
    if (_rings.isEmpty) {
      return const [_InfoCard(text: 'No visitors yet. Rings will appear here.')];
    }
    return [
      for (final ring in _rings) ...[RingCard(ring: ring, now: now), const SizedBox(height: 10)],
      if (_cursor != null)
        Center(
          child: _loadingMore
              ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator())
              : TextButton(onPressed: _loadMore, child: const Text('Show older visitors')),
        ),
    ];
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(20), boxShadow: kCardShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: AppText.body),
          ?action,
        ],
      ),
    );
  }
}
