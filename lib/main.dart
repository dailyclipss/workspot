import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'theme/app_theme.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'services/theme_service.dart';
import 'services/app_language.dart';
import 'config/feature_flags.dart';
import 'services/iap_service.dart';
import 'services/presence_service.dart';
import 'screens/home_map_screen.dart';
import 'screens/onboarding_screen.dart';
import 'widgets/legal_footer.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kIsWeb) {
    usePathUrlStrategy();
  }

  Object? startupError;
  if (!kIsWeb) {
    try {
      await MobileAds.instance.initialize();
    } catch (error, stackTrace) {
      // Ads are non-critical: log and continue without them.
      debugPrint('MobileAds initialization failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
  try {
    await Supabase.initialize(
      url: 'https://erlguuogmrgyhuhbecny.supabase.co',
      publishableKey: 'sb_publishable_r7vI6rcDqvnn5B8W259y9g_xGNjtcTQ',
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.pkce,
        detectSessionInUri: true,
      ),
    );
  } catch (error, stackTrace) {
    debugPrint('Supabase initialization failed: $error');
    debugPrintStack(stackTrace: stackTrace);
    startupError = error;
  }

  await appLang.load();
  if (startupError != null) {
    runApp(StartupErrorApp(error: startupError));
    return;
  }
  runApp(const MyApp());
  if (iapListingsEnabled) {
    // Completes purchases interrupted by an app restart (server-verified).
    try {
      IapService.instance.start();
    } catch (error) {
      debugPrint('IAP listener failed to start: $error');
    }
  }
  try {
    PresenceService.instance.start();
  } catch (error) {
    debugPrint('Presence unavailable: $error');
  }
}

/// Shown when a critical service failed to initialize, so the app renders an
/// error screen instead of crashing before the first frame.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key, required this.error});

  final Object? error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WorkSpot',
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off, size: 64, color: Colors.grey),
                const SizedBox(height: 16),
                const Text(
                  'Could not connect to the service.\nPlease check your internet connection and try again.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
                if (kDebugMode && error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    '$error',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([themeService, appLang]),
      builder: (context, child) {
        return MaterialApp(
          title: 'WorkSpot',
          debugShowCheckedModeBanner: false,

          // DİL PARÇASY (Tətbiqiň dilini göni dolandyrýar)
          locale: Locale(appLang.currentLanguage),

          scrollBehavior: const _AppScrollBehavior(),
          themeMode: themeService.value,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          // Guests and logged-in users both land on the map (Guideline 5.1.1(v)).
          home: const _StartGate(),
          onGenerateRoute: (settings) {
            switch (settings.name) {
              case '/about':
                return _legalRoute(settings, LegalPageType.about);
              case '/contact':
                return _legalRoute(settings, LegalPageType.contact);
              case '/privacy':
                return _legalRoute(settings, LegalPageType.privacy);
              case '/terms':
                return _legalRoute(settings, LegalPageType.terms);
              default:
                return null;
            }
          },
        );
      },
    );
  }

  static Route<dynamic> _legalRoute(RouteSettings settings, LegalPageType type) {
    return MaterialPageRoute(
      settings: settings,
      builder: (_) => LegalPage(type: type),
    );
  }
}

/// Shows the intro once on first launch, then the map. Guests and signed-in
/// users both land on the map (Guideline 5.1.1(v)).
class _StartGate extends StatefulWidget {
  const _StartGate();

  @override
  State<_StartGate> createState() => _StartGateState();
}

class _StartGateState extends State<_StartGate> {
  bool? _showIntro;

  @override
  void initState() {
    super.initState();
    shouldShowOnboarding().then((value) {
      if (mounted) setState(() => _showIntro = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final intro = _showIntro;
    if (intro == null) {
      return Scaffold(backgroundColor: Theme.of(context).colorScheme.surface);
    }
    if (intro) {
      return OnboardingScreen(
        onDone: () => setState(() => _showIntro = false),
      );
    }
    return const HomeMapScreen();
  }
}

/// iOS-style rubber-band scrolling everywhere except Android, which keeps its
/// native clamping/stretch behaviour. Mouse and trackpad drags also scroll, so
/// the Chrome/web build feels like a touch device.
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return const ClampingScrollPhysics();
    }
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
}
