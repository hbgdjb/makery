import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_controller.dart';
import 'core/net/mobile_client.dart';
import 'features/approval/approval_host.dart';
import 'features/connect/connect_page.dart';
import 'features/sessions/sessions_page.dart';
import 'ui/theme.dart';

final mobileClientProvider = Provider<MobileClient>((ref) {
  final client = MobileClient();
  ref.onDispose(client.dispose);
  return client;
});

final appControllerProvider = Provider<AppController>((ref) {
  final controller = AppController(client: ref.watch(mobileClientProvider));
  controller.init();
  ref.onDispose(controller.dispose);
  return controller;
});

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  _registerFontLicenses();
  runApp(const ProviderScope(child: DshMobileApp()));
}

void _registerFontLicenses() {
  LicenseRegistry.addLicense(() async* {
    final allo = await rootBundle.loadString(
      'assets/fonts/licenses/Allo-OFL.txt',
    );
    yield LicenseEntryWithLineBreaks(const ['Allo'], allo);
    final chillRound = await rootBundle.loadString(
      'assets/fonts/licenses/ChillRoundF-OFL.txt',
    );
    yield LicenseEntryWithLineBreaks(const ['寒蝉全圆体 ChillRoundF'], chillRound);
    // smart_latex bundles a patched flutter_math_fork engine (Apache-2.0) and
    // KaTeX's fonts; neither extra license file is picked up by Flutter's
    // generated NOTICES, so register them explicitly.
    final mathEngine = await rootBundle.loadString(
      'assets/fonts/licenses/Apache-2.0-flutter_math_fork.txt',
    );
    yield LicenseEntryWithLineBreaks(const [
      'smart_latex 内置 KaTeX 引擎（flutter_math_fork）',
    ], mathEngine);
    final katexFonts = await rootBundle.loadString(
      'assets/fonts/licenses/MIT-KaTeX-fonts.txt',
    );
    yield LicenseEntryWithLineBreaks(const ['KaTeX 字体'], katexFonts);
  });
}

class DshMobileApp extends ConsumerWidget {
  const DshMobileApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(appControllerProvider);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'MAKERY',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: controller.themeMode,
          // ApprovalHost sits above the Navigator and listens to the gateway
          // stream itself, so a pushed ChatPage route cannot cover it.
          builder: (context, child) {
            final palette = context.palette;
            final dark = Theme.of(context).brightness == Brightness.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value:
                  (dark
                          ? SystemUiOverlayStyle.light
                          : SystemUiOverlayStyle.dark)
                      .copyWith(
                        statusBarColor: Colors.transparent,
                        systemNavigationBarColor: palette.bg,
                        systemNavigationBarIconBrightness: dark
                            ? Brightness.light
                            : Brightness.dark,
                      ),
              child: ApprovalHost(
                client: controller.client,
                child: child ?? const SizedBox.shrink(),
              ),
            );
          },
          home: const RootPage(),
        );
      },
    );
  }
}

class RootPage extends ConsumerWidget {
  const RootPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(appControllerProvider);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final connected =
            controller.phase == ConnectionPhase.connected ||
            controller.phase == ConnectionPhase.reconnecting;
        return connected
            ? SessionsPage(controller: controller)
            : ConnectPage(controller: controller);
      },
    );
  }
}
