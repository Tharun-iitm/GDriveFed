import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:url_launcher/url_launcher.dart';
import 'services/auth_service.dart';
import 'services/background_upload_service.dart';
import 'screens/onboarding_screen.dart';
import 'screens/home_screen.dart';

/// Global theme mode controller — defaults to device system theme.
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier(ThemeMode.system);

const String kPrivacyPolicyUrl = 'https://your-domain.com/privacy';
const String kTermsOfServiceUrl = 'https://your-domain.com/terms';

@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color border;
  final Color accent;
  final Color accentSecondary;
  final Color textPrimary;
  final Color textSecondary;
  final Color textDim;
  final Color danger;
  final Color dangerSurface;
  final Color dangerBorder;
  final Color success;

  const AppColors({
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.accent,
    required this.accentSecondary,
    required this.textPrimary,
    required this.textSecondary,
    required this.textDim,
    required this.danger,
    required this.dangerSurface,
    required this.dangerBorder,
    required this.success,
  });

  static const light = AppColors(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFF7F6F2),
    surfaceAlt: Color(0xFFECEAE3),
    border: Color(0xFFE3E1D8),
    accent: Color(0xFFD97757),
    accentSecondary: Color(0xFFC46243),
    textPrimary: Color(0xFF191918),
    textSecondary: Color(0xFF666560),
    textDim: Color(0xFF9B9992),
    danger: Color(0xFFD14343),
    dangerSurface: Color(0xFFFDF2F2),
    dangerBorder: Color(0xFFF5D0D0),
    success: Color(0xFF2E8555),
  );

  static const dark = AppColors(
    bg: Color(0xFF0D0D0D),
    surface: Color(0xFF171716),
    surfaceAlt: Color(0xFF242422),
    border: Color(0xFF2C2C29),
    accent: Color(0xFFD97757),
    accentSecondary: Color(0xFFE08B6E),
    textPrimary: Color(0xFFECECE9),
    textSecondary: Color(0xFF9B9A94),
    textDim: Color(0xFF63625D),
    danger: Color(0xFFE05C5C),
    dangerSurface: Color(0xFF1F1212),
    dangerBorder: Color(0xFF3D1A1A),
    success: Color(0xFF58D68D),
  );

  @override
  AppColors copyWith({
    Color? bg,
    Color? surface,
    Color? surfaceAlt,
    Color? border,
    Color? accent,
    Color? accentSecondary,
    Color? textPrimary,
    Color? textSecondary,
    Color? textDim,
    Color? danger,
    Color? dangerSurface,
    Color? dangerBorder,
    Color? success,
  }) {
    return AppColors(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      border: border ?? this.border,
      accent: accent ?? this.accent,
      accentSecondary: accentSecondary ?? this.accentSecondary,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textDim: textDim ?? this.textDim,
      danger: danger ?? this.danger,
      dangerSurface: dangerSurface ?? this.dangerSurface,
      dangerBorder: dangerBorder ?? this.dangerBorder,
      success: success ?? this.success,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      border: Color.lerp(border, other.border, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textDim: Color.lerp(textDim, other.textDim, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSurface: Color.lerp(dangerSurface, other.dangerSurface, t)!,
      dangerBorder: Color.lerp(dangerBorder, other.dangerBorder, t)!,
      success: Color.lerp(success, other.success, t)!,
    );
  }
}

extension AppColorsContext on BuildContext {
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.dark;
}

@pragma('vm:entry-point')
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _setupNotifications();
  await BackgroundUploadService.initialize();
  runApp(const GDriveFedApp());
}

Future<void> _setupNotifications() async {
  final plugin = FlutterLocalNotificationsPlugin();

  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  await plugin.initialize(const InitializationSettings(android: androidInit));

  const channel = AndroidNotificationChannel(
    'gdrivefed_uploads',
    'Uploads',
    description: 'Shows upload progress to Google Drive',
    importance: Importance.low,
  );

  final androidPlugin = plugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  await androidPlugin?.createNotificationChannel(channel);
  await androidPlugin?.requestNotificationsPermission();
}

Future<void> openExternalUrl(BuildContext context, String url) async {
  final c = context.colors;
  final uri = Uri.parse(url);
  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open link', style: TextStyle(color: c.textPrimary)),
          backgroundColor: c.surface,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open link', style: TextStyle(color: c.textPrimary)),
          backgroundColor: c.surface,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

class GDriveFedApp extends StatelessWidget {
  const GDriveFedApp({super.key});

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final palette = isDark ? AppColors.dark : AppColors.light;

    return ThemeData(
      brightness: brightness,
      fontFamily: 'Tiempos',
      fontFamilyFallback: const ['Georgia', 'Times New Roman', 'serif'],
      colorScheme: ColorScheme.fromSeed(
        seedColor: palette.accent,
        primary: palette.accent,
        brightness: brightness,
        surface: palette.surface,
      ),
      scaffoldBackgroundColor: palette.bg,
      appBarTheme: AppBarTheme(
        backgroundColor: palette.bg,
        foregroundColor: palette.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return palette.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return palette.accent;
          return palette.surfaceAlt;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return palette.accent;
          return palette.border;
        }),
      ),
      extensions: [palette],
      useMaterial3: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeMode,
      builder: (context, mode, _) {
        return MaterialApp(
          title: 'GDriveFed',
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: _buildTheme(Brightness.light),
          darkTheme: _buildTheme(Brightness.dark),
          home: const AppEntry(),
        );
      },
    );
  }
}

class AppEntry extends StatefulWidget {
  const AppEntry({super.key});

  @override
  State<AppEntry> createState() => _AppEntryState();
}

class _AppEntryState extends State<AppEntry> {
  final _auth = AuthService();
  bool _loading = true;
  bool _setupComplete = false;

  @override
  void initState() {
    super.initState();
    _checkSetup();
  }

  Future<void> _checkSetup() async {
    final complete = await _auth.isSetupComplete();
    setState(() {
      _setupComplete = complete;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (_loading) {
      return Scaffold(
        backgroundColor: c.bg,
        body: Center(
          child: CircularProgressIndicator(color: c.accent),
        ),
      );
    }
    return _setupComplete ? const HomeScreen() : const OnboardingScreen();
  }
}