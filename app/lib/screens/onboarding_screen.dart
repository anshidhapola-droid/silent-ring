import 'package:flutter/material.dart';

import '../router.dart';
import '../services/api.dart';
import '../services/permissions.dart';
import '../services/prefs.dart';
import '../services/push.dart';
import '../theme.dart';
import '../widgets/permission_checklist.dart';

/// Name → mode → phone setup → "You're all set" (FR-40, FR-41, FR-42, FR-52, design §5.9).
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _nameController = TextEditingController();
  final _status = SetupStatus(AlertMode.alarm);
  int _step = 0;
  AlertMode _mode = AlertMode.alarm;
  bool _registering = false;
  String? _error;

  String get _name => _nameController.text.trim();
  bool get _nameValid => _name.isNotEmpty && _name.length <= 30;

  @override
  void initState() {
    super.initState();
    prefs.name().then((name) {
      if (mounted && name.isNotEmpty) setState(() => _nameController.text = name);
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _status.dispose();
    super.dispose();
  }

  void _setMode(AlertMode mode) {
    setState(() => _mode = mode);
    _status.mode = mode;
  }

  /// "Done": save, then `POST /devices`. Only marks onboarding finished once the backend has the
  /// phone, so a failure can simply be retried.
  Future<void> _register() async {
    setState(() {
      _registering = true;
      _error = null;
    });
    try {
      await prefs.setName(_name);
      await prefs.setMode(_mode);
      await push.register(force: true);
      await prefs.setOnboarded(true);
      if (mounted) setState(() => _step = 3);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = "Couldn't register this phone. $e");
    } on Object catch (e) {
      if (mounted) setState(() => _error = "Couldn't register this phone: $e");
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step == 0 || _step == 3,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step--);
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              _Dots(step: _step),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 22),
                  children: [
                    switch (_step) {
                      0 => _nameStep(),
                      1 => _modeStep(),
                      2 => _setupStep(),
                      _ => _doneStep(),
                    },
                  ],
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(22, 0, 22, 22), child: _nav()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(int n, String text) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Step $n of 3', style: AppText.caption.copyWith(fontSize: 15)),
      const SizedBox(height: 4),
      Text(text, style: AppText.title),
      const SizedBox(height: 18),
    ],
  );

  Widget _nameStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading(1, 'What should we call you?'),
      TextField(
        controller: _nameController,
        autofocus: true,
        maxLength: 30,
        textCapitalization: TextCapitalization.words,
        style: AppText.itemTitle,
        decoration: const InputDecoration(hintText: 'e.g. Grandma'),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (_nameValid) setState(() => _step = 1);
        },
      ),
      Text('Other phones see this name when you answer the door.', style: AppText.caption),
    ],
  );

  Widget _modeStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading(2, 'How should this phone alert you?'),
      _ModeCard(
        icon: '📳',
        title: 'Loud alarm',
        description: 'Fills the screen, rings and vibrates',
        selected: _mode == AlertMode.alarm,
        onTap: () => _setMode(AlertMode.alarm),
      ),
      const SizedBox(height: 12),
      _ModeCard(
        icon: '🔔',
        title: 'Gentle notification',
        description: 'A normal notification with sound',
        selected: _mode == AlertMode.normal,
        onTap: () => _setMode(AlertMode.normal),
      ),
    ],
  );

  Widget _setupStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading(3, 'Phone setup'),
      PermissionChecklist(status: _status, showProgress: true),
      ListenableBuilder(
        listenable: _status,
        builder: (context, _) => _blocked
            ? Text(
                'Turn on Full-screen alerts to finish, or go back and choose Gentle notification.',
                style: AppText.body.copyWith(color: kError),
              )
            : const SizedBox.shrink(),
      ),
      if (_error != null) ...[
        const SizedBox(height: 8),
        Text(_error!, style: AppText.body.copyWith(color: kError)),
      ],
    ],
  );

  Widget _doneStep() => Column(
    children: [
      const SizedBox(height: 48),
      const ExcludeSemantics(child: Text('🎉', style: TextStyle(fontSize: 80))),
      const SizedBox(height: 16),
      Text("You're all set", style: AppText.title.copyWith(fontSize: 28), textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(
        'This phone will alert you when the doorbell rings.',
        style: AppText.body,
        textAlign: TextAlign.center,
      ),
    ],
  );

  /// Design §5.6.1: in alarm mode, "Done" stays disabled until full-screen intent is granted.
  bool get _blocked => _mode == AlertMode.alarm && _status.loaded && !_status.fullScreenOk;

  Widget _nav() {
    if (_step == 3) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: () => Navigator.pushReplacementNamed(context, Routes.home),
          child: const Text('Open Silent Ring'),
        ),
      );
    }
    final Widget next = switch (_step) {
      0 => FilledButton(onPressed: _nameValid ? () => setState(() => _step = 1) : null, child: const Text('Next')),
      1 => FilledButton(onPressed: () => setState(() => _step = 2), child: const Text('Next')),
      _ => ListenableBuilder(
        listenable: _status,
        builder: (context, _) => FilledButton(
          onPressed: _registering || !_status.loaded || _blocked ? null : _register,
          child: _registering
              ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3))
              : const Text('Done'),
        ),
      ),
    };
    return Row(
      children: [
        if (_step > 0) ...[
          Expanded(
            flex: 2,
            child: OutlinedButton(onPressed: () => setState(() => _step--), child: const Text('Back')),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(flex: 3, child: next),
      ],
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.step});

  final int step;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Semantics(
        label: 'Step ${step + 1} of 4',
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 4; i++)
              Container(
                width: i == step ? 28 : 10,
                height: 10,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: i <= step ? kPrimary : const Color(0x330D47A1),
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final String icon;
  final String title;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? const Color(0xFFE3F2FD) : kCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: selected ? kPrimary : const Color(0x1F000000), width: selected ? 3 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                ExcludeSemantics(child: Text(icon, style: const TextStyle(fontSize: 40))),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: AppText.cardTitle),
                      Text(description, style: AppText.body.copyWith(color: kTextSecondary)),
                    ],
                  ),
                ),
                if (selected) const Icon(Icons.check_circle, color: kPrimary, size: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
