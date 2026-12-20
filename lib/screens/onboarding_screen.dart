import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_language.dart';

const String _seenKey = 'onboarding_seen_v1';

/// Whether the intro should be shown (first launch only).
Future<bool> shouldShowOnboarding() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return !(prefs.getBool(_seenKey) ?? false);
  } catch (_) {
    return false;
  }
}

Future<void> markOnboardingSeen() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_seenKey, true);
  } catch (_) {}
}

class _Slide {
  const _Slide({
    required this.icon,
    required this.titleKey,
    required this.bodyKey,
    required this.colors,
    required this.satellites,
  });

  final IconData icon;
  final String titleKey;
  final String bodyKey;
  final List<Color> colors;
  final List<IconData> satellites;
}

const List<_Slide> _slides = [
  _Slide(
    icon: CupertinoIcons.map,
    titleKey: 'ob_1_title',
    bodyKey: 'ob_1_body',
    colors: [Color(0xFF3B82F6), Color(0xFF1D4ED8)],
    satellites: [
      Icons.storefront_rounded,
      Icons.restaurant_rounded,
      Icons.local_cafe_rounded,
    ],
  ),
  _Slide(
    icon: Icons.touch_app_rounded,
    titleKey: 'ob_2_title',
    bodyKey: 'ob_2_body',
    colors: [Color(0xFF8B5CF6), Color(0xFF6D28D9)],
    satellites: [
      CupertinoIcons.phone_fill,
      CupertinoIcons.chat_bubble_fill,
      CupertinoIcons.bookmark_fill,
    ],
  ),
  _Slide(
    icon: Icons.add_business_rounded,
    titleKey: 'ob_3_title',
    bodyKey: 'ob_3_body',
    colors: [Color(0xFF10B981), Color(0xFF047857)],
    satellites: [
      CupertinoIcons.star_fill,
      CupertinoIcons.eye_fill,
      Icons.verified_rounded,
    ],
  ),
];

/// Three-slide intro shown once. Calls [onDone] when finished or skipped.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _controller = PageController();
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    await markOnboardingSeen();
    if (mounted) widget.onDone();
  }

  void _next() {
    if (_page == _slides.length - 1) {
      _finish();
    } else {
      _controller.nextPage(
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final last = _page == _slides.length - 1;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 12, 0),
                    child: AnimatedOpacity(
                      opacity: last ? 0 : 1,
                      duration: const Duration(milliseconds: 200),
                      child: TextButton(
                        onPressed: last ? null : _finish,
                        child: Text(appLang.translate('ob_skip')),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _slides.length,
                    onPageChanged: (i) => setState(() => _page = i),
                    itemBuilder: (context, i) => _SlideView(slide: _slides[i]),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _slides.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOut,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: i == _page ? 26 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: i == _page
                              ? scheme.primary
                              : scheme.outlineVariant,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _next,
                      child: Text(
                        appLang.translate(last ? 'ob_start' : 'ob_next'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SlideView extends StatelessWidget {
  const _SlideView({required this.slide});

  final _Slide slide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    Widget satellite(IconData icon, Alignment align, double size) => Align(
          alignment: align,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: scheme.surface,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: slide.colors.last.withOpacity(0.25),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Icon(icon, size: size * 0.5, color: slide.colors.first),
          ),
        );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 280,
            height: 280,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 250,
                  height: 250,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: slide.colors.first.withOpacity(0.10),
                  ),
                ),
                Container(
                  width: 170,
                  height: 170,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: slide.colors,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: slide.colors.last.withOpacity(0.35),
                        blurRadius: 30,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Icon(slide.icon, size: 84, color: Colors.white),
                ),
                satellite(slide.satellites[0], const Alignment(-0.92, -0.55), 54),
                satellite(slide.satellites[1], const Alignment(0.95, -0.15), 48),
                satellite(slide.satellites[2], const Alignment(-0.55, 0.92), 50),
              ],
            ),
          ),
          const SizedBox(height: 36),
          Text(
            appLang.translate(slide.titleKey),
            textAlign: TextAlign.center,
            style: text.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            appLang.translate(slide.bodyKey),
            textAlign: TextAlign.center,
            style: text.bodyLarge?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
