import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:convert';
import '../models/account.dart';
import 'oauth_service.dart';

class AuthService {
  static const _storage = FlutterSecureStorage();
  static const _accountsKey = 'connected_accounts';
  static const _masterKey = 'master_account';

  final _oauth = OAuthService();

  // Interactive sign-in — only used in onboarding screen
  Future<OAuthAccount?> signInAccount() async {
    return await _oauth.signInNewAccount();
  }

  // Silent — no UI ever. Auto-refreshes using stored refresh token.
  Future<Map<String, String>?> getAuthHeaders(String email) async {
    return await _oauth.getAuthHeaders(email);
  }

  // Kept for compatibility — now just calls the same silent path
  Future<Map<String, String>?> refreshAuthHeaders(String email) async {
    return await _oauth.getAuthHeaders(email);
  }

  Future<void> saveMasterAccount(DriveAccount account) async {
    await _storage.write(key: _masterKey, value: jsonEncode(account.toJson()));
  }

  Future<DriveAccount?> getMasterAccount() async {
    final raw = await _storage.read(key: _masterKey);
    if (raw == null) return null;
    return DriveAccount.fromJson(jsonDecode(raw));
  }

  Future<void> saveStorageAccounts(List<DriveAccount> accounts) async {
    final raw = jsonEncode(accounts.map((a) => a.toJson()).toList());
    await _storage.write(key: _accountsKey, value: raw);
  }

  Future<List<DriveAccount>> getStorageAccounts() async {
    final raw = await _storage.read(key: _accountsKey);
    if (raw == null) return [];
    final list = jsonDecode(raw) as List;
    return list.map((a) => DriveAccount.fromJson(a)).toList();
  }

  Future<bool> isSetupComplete() async {
    final master = await getMasterAccount();
    final storage = await getStorageAccounts();
    return master != null && storage.isNotEmpty;
  }

  Future<void> signOutAll() async {
    final master = await getMasterAccount();
    final storage = await getStorageAccounts();
    final emails = [
      if (master != null) master.email,
      ...storage.map((a) => a.email),
    ];
    await _oauth.signOutAll(emails);
    await _storage.deleteAll();
  }
}