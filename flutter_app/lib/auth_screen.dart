import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'api.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.api, required this.onLogin});
  final EcoRouteApi api;
  final ValueChanged<EcoRouteApi> onLogin;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final username = TextEditingController();
  final confirm = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  EcoRouteApi get api => widget.api;
  bool registering = false, busy = false, hidden = true;
  String? error;
  bool success = false;

  @override
  void dispose() {
    username.dispose();
    confirm.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  void switchForm({bool registered = false}) {
    password.clear();
    confirm.clear();
    setState(() {
      registering = !registering;
      hidden = true;
      success = registered;
      error = null;
    });
  }

  Future<void> submit() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    final address = email.text.trim();
    setState(() {
      success = false;
      error = null;
      if (!address.contains('@') || password.text.isEmpty) {
        error = 'Enter your email address and password.';
      }
      if (registering && username.text.trim().isEmpty)
        error = 'Choose a username.';
      if (registering && password.text != confirm.text)
        error = 'Passwords do not match.';
      busy = error == null;
    });
    if (!busy) return;
    try {
      if (registering) {
        await api.register(
            address, password.text, username.text.trim(), confirm.text);
        if (mounted) switchForm(registered: true);
      } else {
        await api.login(address, password.text);
        if (mounted) widget.onLogin(api);
      }
    } on DioException catch (e) {
      final data = e.response?.data;
      final messages = data is Map
          ? data.values.whereType<List>().expand((v) => v).join(' ')
          : '';
      error = switch (e.response?.statusCode) {
        401 => 'Incorrect email or password.',
        429 => 'Too many attempts. Please try again later.',
        400 when messages.isNotEmpty => messages,
        _ => 'Could not reach EcoRoute. Check your connection and try again.',
      };
    } catch (_) {
      error = 'We couldn’t finish that. Please try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = registering ? 'Create account' : 'Log in';
    return Scaffold(
        body: SafeArea(
            child: Center(
                child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Icon(Icons.eco, size: 54, color: theme.colorScheme.primary),
            Text('EcoRoute',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium),
            const SizedBox(height: 24),
            Text(title, style: theme.textTheme.headlineSmall),
            if (success)
              Text('Registration successful! Please log in.',
                  style: TextStyle(color: theme.colorScheme.primary)),
            const SizedBox(height: 20),
            if (registering) ...[
              TextField(
                  controller: username,
                  enabled: !busy,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                      labelText: 'Username',
                      helperText: '3–30 letters, numbers or underscores',
                      border: OutlineInputBorder())),
              const SizedBox(height: 16),
            ],
            TextField(
                controller: email,
                autofillHints: const [AutofillHints.email],
                enabled: !busy,
                autocorrect: false,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                    labelText: 'Email', border: OutlineInputBorder())),
            const SizedBox(height: 16),
            TextField(
                controller: password,
                autofillHints: [
                  registering
                      ? AutofillHints.newPassword
                      : AutofillHints.password
                ],
                enabled: !busy,
                obscureText: hidden,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction:
                    registering ? TextInputAction.next : TextInputAction.done,
                onSubmitted: registering ? null : (_) => submit(),
                decoration: InputDecoration(
                    labelText: 'Password',
                    border: const OutlineInputBorder(),
                    helperText:
                        registering ? 'Use at least 8 characters.' : null,
                    suffixIcon: IconButton(
                        tooltip: hidden ? 'Show password' : 'Hide password',
                        onPressed: () => setState(() => hidden = !hidden),
                        icon: Icon(hidden
                            ? Icons.visibility
                            : Icons.visibility_off)))),
            if (registering) ...[
              const SizedBox(height: 16),
              TextField(
                  controller: confirm,
                  enabled: !busy,
                  obscureText: hidden,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => submit(),
                  decoration: const InputDecoration(
                      labelText: 'Confirm password',
                      border: OutlineInputBorder())),
            ],
            if (error != null)
              Text(error!, style: TextStyle(color: theme.colorScheme.error)),
            const SizedBox(height: 20),
            FilledButton(
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50)),
                onPressed: busy ? null : submit,
                child: Text(busy ? 'Please wait…' : title)),
            TextButton(
                onPressed: busy ? null : () => switchForm(),
                child: Text(registering
                    ? 'Already registered? Log in'
                    : 'New to EcoRoute? Create account')),
          ])),
    ))));
  }
}
