import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/auth_controller.dart';
import '../data/auth_repository.dart';
import '../data/checkout_repository.dart';
import 'checkout_screen.dart';
import 'theme.dart';

/// Opens sign-in; completes with true when the customer signed in.
Future<bool> openLogin(BuildContext context, AuthController auth, {String? reason}) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => LoginScreen(auth: auth, reason: reason),
      ),
    ) ??
    false;

/// Two steps: e-mail, then the code from the letter. No passwords, no SMS.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.auth, this.reason});

  final AuthController auth;

  /// Why we ask (e.g. "Чтобы оформить заказ, войдите").
  final String? reason;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  OtpChallenge? _challenge;
  String? _error;
  bool _busy = false;
  int _resendIn = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  void _startTimer(Duration d) {
    _timer?.cancel();
    _resendIn = d.inSeconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _resendIn = _resendIn > 0 ? _resendIn - 1 : 0);
      if (_resendIn == 0) t.cancel();
    });
  }

  Future<void> _guard(Future<void> Function() op) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await op();
    } on AuthException catch (e) {
      if (e.retryAfter != null) _startTimer(e.retryAfter!);
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Нет связи с сервером. Проверьте интернет и попробуйте ещё раз');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() => _guard(() async {
    final ch = await widget.auth.requestCode(_email.text);
    _code.clear();
    setState(() => _challenge = ch);
    _startTimer(ch.resendAfter);
  });

  Future<void> _verify() => _guard(() async {
    await widget.auth.verify(_challenge!, _email.text, _code.text);
    if (mounted) Navigator.of(context).pop(true);
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final ch = _challenge;
    return Scaffold(
      appBar: AppBar(title: const Text('Вход')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Hw.s3),
          children: [
            const SizedBox(height: Hw.s3),
            const Center(child: Wordmark(height: 44)),
            const SizedBox(height: Hw.s5),
            if (ch == null) ...[
              Text(widget.reason ?? 'Войдите по почте', style: t.headlineSmall),
              const SizedBox(height: Hw.s2),
              Text(
                'Пришлём код для входа. Пароль не нужен. Если вы уже покупали на сайте, '
                'укажите ту же почту — заказы и бонусы будут общими.',
                style: t.bodyMedium!.copyWith(color: Hw.muted),
              ),
              const SizedBox(height: Hw.s4),
              TextField(
                key: const Key('login-email'),
                controller: _email,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _busy ? null : _sendCode(),
                decoration: InputDecoration(hintText: 'Электронная почта', errorText: _error),
              ),
              const SizedBox(height: Hw.s4),
              FilledButton(
                key: const Key('login-send'),
                onPressed: _busy ? null : _sendCode,
                child: _busy ? const _Spinner() : const Text('Получить код'),
              ),
            ] else ...[
              Text('Введите код из письма', style: t.headlineSmall),
              const SizedBox(height: Hw.s2),
              Text.rich(
                TextSpan(
                  text: 'Отправили на ',
                  children: [
                    TextSpan(
                      text: _email.text.trim(),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                style: t.bodyMedium!.copyWith(color: Hw.muted),
              ),
              if (ch.demoCode != null) ...[
                const SizedBox(height: Hw.s3),
                Container(
                  padding: const EdgeInsets.all(Hw.s3),
                  decoration: BoxDecoration(color: Hw.milk, borderRadius: BorderRadius.circular(Hw.rPanel)),
                  child: Text('Демо-сборка: письма не отправляются. Код: ${ch.demoCode}', style: t.bodyMedium),
                ),
              ],
              const SizedBox(height: Hw.s4),
              TextField(
                key: const Key('login-code'),
                controller: _code,
                autofocus: true,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                maxLength: ch.codeLength,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                textAlign: TextAlign.center,
                style: t.headlineSmall!.copyWith(letterSpacing: 8),
                decoration: InputDecoration(counterText: '', hintText: '•' * ch.codeLength, errorText: _error),
                onChanged: (v) {
                  if (v.length == ch.codeLength && !_busy) unawaited(_verify());
                },
              ),
              const SizedBox(height: Hw.s4),
              FilledButton(
                key: const Key('login-verify'),
                onPressed: _busy ? null : _verify,
                child: _busy ? const _Spinner() : const Text('Войти'),
              ),
              const SizedBox(height: Hw.s2),
              TextButton(
                onPressed: _busy || _resendIn > 0 ? null : _sendCode,
                child: Text(_resendIn > 0 ? 'Отправить код ещё раз через $_resendIn с' : 'Отправить код ещё раз'),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _challenge = null;
                        _error = null;
                      }),
                child: const Text('Изменить почту'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Hw.beige));
}

/// Header button: account (signed in) or sign-in.
class AccountButton extends StatelessWidget {
  const AccountButton({super.key, required this.auth, this.orders});

  final AuthController auth;

  /// Order history; null hides "Мои заказы".
  final CheckoutRepository? Function()? orders;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: auth,
    builder: (context, _) => IconButton(
      key: const Key('account'),
      tooltip: auth.signedIn ? 'Профиль' : 'Войти',
      icon: Icon(auth.signedIn ? Icons.person : Icons.person_outline),
      onPressed: () => auth.signedIn
          ? Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => AccountScreen(auth: auth, orders: orders?.call()),
              ),
            )
          : openLogin(context, auth),
    ),
  );
}

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, required this.auth, this.orders});

  final AuthController auth;
  final CheckoutRepository? orders;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Профиль')),
      body: ListView(
        padding: const EdgeInsets.all(Hw.s3),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(Hw.s3),
              child: Row(
                children: [
                  const Icon(Icons.mail_outline),
                  const SizedBox(width: Hw.s3),
                  Expanded(child: Text(auth.email ?? 'Вы вошли', style: t.bodyLarge)),
                ],
              ),
            ),
          ),
          const SizedBox(height: Hw.s3),
          if (orders != null) ...[
            Card(
              child: ListTile(
                key: const Key('my-orders'),
                leading: const Icon(Icons.receipt_long_outlined),
                title: const Text('Мои заказы'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () =>
                    Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => OrdersScreen(repository: orders!))),
              ),
            ),
            const SizedBox(height: Hw.s3),
          ],
          Text('Бонусы появятся здесь в следующих сборках.', style: t.bodyMedium!.copyWith(color: Hw.muted)),
          const SizedBox(height: Hw.s5),
          OutlinedButton(
            key: const Key('logout'),
            onPressed: () async {
              await auth.logout();
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
  }
}
