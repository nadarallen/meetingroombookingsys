import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/presentation/viewmodels/auth_view_model.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  bool _initTriggered = false;
  bool _timedOut = false;
  Timer? _timeoutTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initTriggered) {
      _initTriggered = true;
      _startTimeout();
      context.read<AuthViewModel>().init();
    }
  }

  void _startTimeout() {
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(const Duration(seconds: 10), () {
      if (mounted && !context.read<AuthViewModel>().isInitialized) {
        setState(() => _timedOut = true);
      }
    });
  }

  void _retry() {
    setState(() => _timedOut = false);
    _startTimeout();
    context.read<AuthViewModel>().init();
  }

  @override
  void dispose() {
    _timeoutTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();

    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Meeting Room Booking',
                style: Theme.of(context).textTheme.headlineMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              if (!auth.isInitialized) ...[
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                Text(
                  _timedOut
                      ? 'Taking longer than expected.'
                      : 'Checking authentication...',
                  textAlign: TextAlign.center,
                ),
                if (_timedOut) ...[
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _retry,
                    child: const Text('Try again'),
                  ),
                ],
              ] else ...[
                const Text('Loading completed'),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
