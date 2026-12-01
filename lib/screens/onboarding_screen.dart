import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../models/account.dart';
import 'home_screen.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _auth = AuthService();

  late final TapGestureRecognizer _termsRecognizer;
  late final TapGestureRecognizer _privacyRecognizer;

  // 0 = pick master, 1 = add storage accounts
  int _step = 0;
  bool _loading = false;

  DriveAccount? _masterAccount;
  final List<DriveAccount> _storageAccounts = [];

  @override
  void initState() {
    super.initState();
    _termsRecognizer = TapGestureRecognizer()
      ..onTap = () => openExternalUrl(context, kTermsOfServiceUrl);
    _privacyRecognizer = TapGestureRecognizer()
      ..onTap = () => openExternalUrl(context, kPrivacyPolicyUrl);
  }

  @override
  void dispose() {
    _termsRecognizer.dispose();
    _privacyRecognizer.dispose();
    super.dispose();
  }

  Future<void> _signInMaster() async {
    setState(() => _loading = true);
    try {
      final account = await _auth.signInAccount();
      if (account == null) {
        setState(() => _loading = false);
        return;
      }
      final master = DriveAccount(
        email: account.email,
        displayName: account.displayName ?? account.email,
        photoUrl: account.photoUrl ?? '',
        isMaster: true,
      );
      await _auth.saveMasterAccount(master);
      setState(() {
        _masterAccount = master;
        _step = 1;
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      _showError('Sign in failed. Try again.');
    }
  }

  Future<void> _addStorageAccount() async {
    setState(() => _loading = true);
    try {
      final account = await _auth.signInAccount();
      if (account == null) {
        setState(() => _loading = false);
        return;
      }

      if (account.email == _masterAccount?.email) {
        setState(() => _loading = false);
        _showError('Master account cannot be a storage account.');
        return;
      }

      if (_storageAccounts.any((a) => a.email == account.email)) {
        setState(() => _loading = false);
        _showError('${account.email} is already added.');
        return;
      }

      final storage = DriveAccount(
        email: account.email,
        displayName: account.displayName ?? account.email,
        photoUrl: account.photoUrl ?? '',
        isMaster: false,
      );

      setState(() {
        _storageAccounts.add(storage);
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      _showError('Sign in failed. Try again.');
    }
  }

  Future<void> _finish() async {
    await _auth.saveStorageAccounts(_storageAccounts);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  void _showError(String msg) {
    final c = context.colors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: TextStyle(color: c.textPrimary)),
        backgroundColor: c.surface,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _step == 0 ? _buildStepMaster() : _buildStepStorage(),
        ),
      ),
    );
  }

  Widget _buildStepMaster() {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 40),
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: c.accent.withOpacity(0.12),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.accent.withOpacity(0.35)),
          ),
          child: Icon(Icons.hub_outlined, color: c.accent, size: 30),
        ),
        const SizedBox(height: 28),
        Text(
          'Your drives,\none place.',
          style: TextStyle(
            color: c.textPrimary,
            fontSize: 34,
            fontWeight: FontWeight.w700,
            height: 1.18,
            letterSpacing: -0.6,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Pool multiple Google Drive accounts into a single unified storage space.',
          style: TextStyle(color: c.textSecondary, fontSize: 15, height: 1.6),
        ),
        const SizedBox(height: 44),
        _stepRow('1', 'Sign in with master account', 'Manages your index and identity', true),
        const SizedBox(height: 14),
        _stepRow('2', 'Add storage accounts', 'Up to any number of Google accounts', false),
        const SizedBox(height: 14),
        _stepRow('3', 'Upload and access files', 'App handles routing automatically', false),
        const Spacer(),
        _primaryButton(
          label: 'Sign in with Master account',
          icon: Icons.account_circle_outlined,
          onTap: _loading ? null : _signInMaster,
          loading: _loading,
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            'You\'ll sign in with Google — no passwords stored',
            style: TextStyle(
              color: c.textSecondary.withOpacity(0.85),
              fontSize: 12,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: RichText(
            textAlign: TextAlign.center,
            text: TextSpan(
              style: TextStyle(
                fontFamily: 'Tiempos',
                fontFamilyFallback: const ['Georgia', 'Times New Roman', 'serif'],
                color: c.textDim,
                fontSize: 11,
                height: 1.5,
              ),
              children: [
                const TextSpan(text: 'By signing in, you agree to our '),
                TextSpan(
                  text: 'Terms of Service',
                  style: TextStyle(
                    color: c.accent,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.underline,
                    decorationColor: c.accent,
                  ),
                  recognizer: _termsRecognizer,
                ),
                const TextSpan(text: ' and '),
                TextSpan(
                  text: 'Privacy Policy',
                  style: TextStyle(
                    color: c.accent,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.underline,
                    decorationColor: c.accent,
                  ),
                  recognizer: _privacyRecognizer,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStepStorage() {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Row(
          children: [
            GestureDetector(
              onTap: () => setState(() => _step = 0),
              child: Icon(Icons.arrow_back_ios, color: c.textSecondary, size: 18),
            ),
            const SizedBox(width: 10),
            Text(
              'Add storage accounts',
              style: TextStyle(
                color: c.textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Each account adds 15 GB to your pool.',
          style: TextStyle(color: c.textSecondary, fontSize: 14),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: c.accent.withOpacity(0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.accent.withOpacity(0.25)),
          ),
          child: Row(
            children: [
              AccountAvatar(
                photoUrl: _masterAccount?.photoUrl,
                fallbackText: AccountAvatar.initial(_masterAccount?.displayName),
                size: 30,
                gradientFallback: true,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Master account',
                      style: TextStyle(
                        color: c.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _masterAccount?.email ?? '',
                      style: TextStyle(color: c.textPrimary, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (_storageAccounts.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border),
            ),
            child: Column(
              children: [
                Icon(Icons.storage_outlined, color: c.textDim, size: 32),
                const SizedBox(height: 10),
                Text(
                  'No storage accounts yet',
                  style: TextStyle(color: c.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 4),
                Text(
                  'Add at least one below',
                  style: TextStyle(color: c.textDim, fontSize: 12),
                ),
              ],
            ),
          )
        else
          ...(_storageAccounts.asMap().entries.map((entry) => _accountTile(entry.value, entry.key))),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: _loading ? null : _addStorageAccount,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border),
            ),
            child: _loading
                ? Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.accent,
                      ),
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add, color: c.accent, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        'Add storage account',
                        style: TextStyle(
                          color: c.accent,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        const Spacer(),
        _primaryButton(
          label: 'Finish setup',
          icon: Icons.check,
          onTap: _storageAccounts.isEmpty ? null : _finish,
          loading: false,
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            '${_storageAccounts.length} account${_storageAccounts.length == 1 ? '' : 's'} added · ${_storageAccounts.length * 15} GB total',
            style: TextStyle(color: c.textSecondary, fontSize: 12),
          ),
        ),
      ],
    );
  }

  Widget _accountTile(DriveAccount account, int index) {
    final c = context.colors;
    const colors = [
      Color(0xFFD97757),
      Color(0xFF4F9D69),
      Color(0xFFD49B35),
      Color(0xFF6B8EAE),
      Color(0xFF9B7EDE),
    ];
    final color = colors[index % colors.length];

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          AccountAvatar(
            photoUrl: account.photoUrl,
            fallbackText: 'A${index + 1}',
            size: 34,
            ringColor: color,
            fallbackColor: color,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account.email,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '15 GB available',
                  style: TextStyle(color: c.textSecondary, fontSize: 11),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _storageAccounts.removeAt(index)),
            child: Icon(Icons.close, color: c.textDim, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _stepRow(String num, String title, String sub, bool active) {
    final c = context.colors;
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: active ? c.accent.withOpacity(0.14) : c.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active ? c.accent.withOpacity(0.35) : c.border,
            ),
          ),
          child: Center(
            child: Text(
              num,
              style: TextStyle(
                color: active ? c.accent : c.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: c.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              sub,
              style: TextStyle(color: c.textSecondary, fontSize: 11),
            ),
          ],
        ),
      ],
    );
  }

  Widget _primaryButton({
    required String label,
    required IconData icon,
    required VoidCallback? onTap,
    required bool loading,
  }) {
    final c = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedOpacity(
        opacity: onTap == null ? 0.4 : 1.0,
        duration: const Duration(milliseconds: 200),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: c.accent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: loading
              ? const Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  ),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}