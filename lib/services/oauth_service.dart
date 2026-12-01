import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class OAuthAccount {
  final String email;
  final String displayName;
  final String photoUrl;

  OAuthAccount({
    required this.email,
    required this.displayName,
    required this.photoUrl,
  });
}

class OAuthService {
  static const _storage = FlutterSecureStorage();

  // ── REPLACE THESE TWO WITH YOUR OWN VALUES FROM STEP 1 ──
  static const _clientId = '40153941338-3ttr06plr3m9sjinvpehnocuhnf6llhr.apps.googleusercontent.com';
  static const _customScheme = 'com.googleusercontent.apps.40153941338-3ttr06plr3m9sjinvpehnocuhnf6llhr';
  // ──────────────────────────────────────────────────────

  static const _redirectUri = '$_customScheme:/oauth2redirect';
  static const _authEndpoint = 'https://accounts.google.com/o/oauth2/v2/auth';
  static const _tokenEndpoint = 'https://oauth2.googleapis.com/token';
  static const _scopes =
      'email profile https://www.googleapis.com/auth/drive.file https://www.googleapis.com/auth/drive.appdata https://www.googleapis.com/auth/drive.readonly';

  String _generateCodeVerifier() {
    final random = Random.secure();
    final values = List<int>.generate(64, (i) => random.nextInt(256));
    return base64UrlEncode(values).replaceAll('=', '');
  }

  String _generateCodeChallenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  // Full interactive sign-in — only called once per account, during onboarding
  Future<OAuthAccount?> signInNewAccount() async {
    final verifier = _generateCodeVerifier();
    final challenge = _generateCodeChallenge(verifier);

    final authUrl = Uri.parse(_authEndpoint).replace(queryParameters: {
      'client_id': _clientId,
      'redirect_uri': _redirectUri,
      'response_type': 'code',
      'scope': _scopes,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'prompt': 'select_account consent',
      'access_type': 'offline',
    });

    try {
      final result = await FlutterWebAuth2.authenticate(
        url: authUrl.toString(),
        callbackUrlScheme: _customScheme,
      );

      final code = Uri.parse(result).queryParameters['code'];
      if (code == null) return null;

      final tokenResp = await http.post(
        Uri.parse(_tokenEndpoint),
        body: {
          'client_id': _clientId,
          'code': code,
          'code_verifier': verifier,
          'grant_type': 'authorization_code',
          'redirect_uri': _redirectUri,
        },
      );

      if (tokenResp.statusCode != 200) {
        print('Token exchange failed: ${tokenResp.body}');
        return null;
      }

      final tokens = jsonDecode(tokenResp.body);
      final accessToken = tokens['access_token'];
      final refreshToken = tokens['refresh_token'];
      final expiresIn = tokens['expires_in'] ?? 3600;

      // Get user info
      final userResp = await http.get(
        Uri.parse('https://www.googleapis.com/oauth2/v2/userinfo'),
        headers: {'Authorization': 'Bearer $accessToken'},
      );
      final user = jsonDecode(userResp.body);
      final email = user['email'];
      if (email == null) return null;

      // Persist refresh token forever, access token with expiry
      await _storage.write(key: 'refresh_$email', value: refreshToken);
      await _storage.write(key: 'access_$email', value: accessToken);
      await _storage.write(
        key: 'access_exp_$email',
        value: (DateTime.now().millisecondsSinceEpoch + expiresIn * 1000).toString(),
      );

      return OAuthAccount(
        email: email,
        displayName: user['name'] ?? email,
        photoUrl: user['picture'] ?? '',
      );
    } catch (e) {
      print('OAuth sign in error: $e');
      return null;
    }
  }

  // Silent — gets a valid access token, refreshing via refresh_token if expired.
  // Never shows any UI.
  Future<String?> getAccessToken(String email) async {
    final expRaw = await _storage.read(key: 'access_exp_$email');
    final exp = expRaw != null ? int.tryParse(expRaw) : null;

    // Still valid (with 1 min buffer)
    if (exp != null && DateTime.now().millisecondsSinceEpoch < exp - 60000) {
      return await _storage.read(key: 'access_$email');
    }

    // Expired — refresh silently using refresh_token
    final refreshToken = await _storage.read(key: 'refresh_$email');
    if (refreshToken == null) return null;

    try {
      final resp = await http.post(
        Uri.parse(_tokenEndpoint),
        body: {
          'client_id': _clientId,
          'refresh_token': refreshToken,
          'grant_type': 'refresh_token',
        },
      );
      if (resp.statusCode != 200) {
        print('Refresh failed: ${resp.body}');
        return null;
      }
      final tokens = jsonDecode(resp.body);
      final accessToken = tokens['access_token'];
      final expiresIn = tokens['expires_in'] ?? 3600;

      await _storage.write(key: 'access_$email', value: accessToken);
      await _storage.write(
        key: 'access_exp_$email',
        value: (DateTime.now().millisecondsSinceEpoch + expiresIn * 1000).toString(),
      );
      return accessToken;
    } catch (e) {
      print('Token refresh error: $e');
      return null;
    }
  }

  Future<Map<String, String>?> getAuthHeaders(String email) async {
    final token = await getAccessToken(email);
    if (token == null) return null;
    return {'Authorization': 'Bearer $token'};
  }

  Future<void> signOut(String email) async {
    await _storage.delete(key: 'refresh_$email');
    await _storage.delete(key: 'access_$email');
    await _storage.delete(key: 'access_exp_$email');
  }

  Future<void> signOutAll(List<String> emails) async {
    for (final e in emails) {
      await signOut(e);
    }
  }
}