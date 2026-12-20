import 'dart:async';
import 'package:chatterloop_app/core/auth/realm_access_recovery.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/entity_api.dart';

import 'package:chatterloop_app/core/auth/auth_controller.dart';
import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/location/device_location.dart';
import 'package:chatterloop_app/core/location/map_navigation_audio.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/utils/app_messenger.dart';
import 'package:chatterloop_app/core/utils/gallery_picker.dart';
import 'package:chatterloop_app/core/calls/call_background.dart';
import 'package:chatterloop_app/core/calls/call_overlay.dart';
import 'package:chatterloop_app/core/notifications/notification_renderer.dart';
import 'package:chatterloop_app/core/notifications/push_notification_service.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/routes/app_router.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/core/ui/system_update_controller.dart';
import 'package:chatterloop_app/core/ui/system_update_host.dart';
import 'package:chatterloop_app/core/utils/endpoints.dart';
import 'package:chatterloop_app/core/utils/upload_limits.dart';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'firebase_options.dart';

// Background message handler
@pragma(
    'vm:entry-point') // Required for background handlers in newer Flutter versions
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // This runs in its OWN isolate, spawned cold for every push: nothing set up
  // in main() exists here - no Redux store, no router, and crucially no
  // registered plugins. Both lines below are prerequisites for touching any
  // plugin (local notifications, shared_preferences, path_provider) at all.
  DartPluginRegistrant.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Data-only pushes are never displayed by the OS - that's precisely why the
  // backend sends them that way (see push_payload.dart): it hands us the
  // chance to draw the threaded, per-conversation tray layout ourselves.
  await NotificationRenderer.render(message.data);
}

/// Warms the image cache for the splash logo.
///
/// Failures are ignored: a missing or unreadable asset must not stop the app
/// from starting - the logo just loads the old way.
Future<void> _precacheLogos() async {
  for (final asset in const [
    'assets/images/chatterloop.png',
    'assets/images/chatterloop-dark.png',
  ]) {
    final stream = AssetImage(asset).resolve(ImageConfiguration.empty);
    final done = Completer<void>();
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (_, __) {
        stream.removeListener(listener);
        if (!done.isCompleted) done.complete();
      },
      onError: (_, __) {
        stream.removeListener(listener);
        if (!done.isCompleted) done.complete();
      },
    );
    stream.addListener(listener);
    await done.future;
  }
}

void main() async {
// 2. Ensure Flutter bindings are initialized
  WidgetsFlutterBinding.ensureInitialized();

  // 3. Initialize Firebase using the generated configuration
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // 4. Set the background handler
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  // Picking photos and videos opens the gallery, not the file browser.
  useGalleryPicker();

  // Upload limits per feature, from the server - refreshed every launch,
  // in the background (the last known values apply meanwhile).
  unawaited(UploadLimits.load(apiUrl: Endpoints().apiUrl));

  // The bundled Inter font's licence (SIL OFL 1.1), listed with every
  // package's - the licence asks to travel with the font.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const ['Inter'],
        await rootBundle.loadString('assets/fonts/Inter-OFL.txt'));
  });

  // 5. Decode the logo BEFORE the first frame.
  //
  // The splash screen's text is laid out synchronously while Image.asset
  // resolves and decodes asynchronously, so the logo popped in a beat after
  // the words - the app's very first impression was of something half-loaded.
  // Warming the image cache here means the widget finds it already decoded and
  // paints it in the same frame as the text.
  //
  // Both variants, because the theme isn't known yet and picking the wrong one
  // would just move the pop to whoever is on the other theme. They are small,
  // and this is once per launch.
  await _precacheLogos();

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final AuthController _authController;
  final _updateController = SystemUpdateController();
  late final GoRouter _router;
  final ThemeController _themeController = ThemeController();
  final _location = DeviceLocationController();
  final _navigationAudio = MapNavigationAudio();
  late final StreamSubscription<AppState> _locationAccountChanges;

  @override
  void initState() {
    super.initState();
    // EDGE-TO-EDGE, and it is what makes the bottom navigation bar theme at
    // all on a modern device.
    //
    // This app targets SDK 36. From SDK 35 (Android 15) Android enforces
    // edge-to-edge and IGNORES `systemNavigationBarColor` outright - so no
    // value set there could ever have worked, and the bar kept the colour of
    // the Android window theme instead (NormalTheme, which is
    // Theme.MaterialComponents.LIGHT - hence a light bar no matter what the
    // in-app toggle said, since that theme follows the OS setting rather than
    // ours).
    //
    // Laying out behind the bars instead means the bar shows the app's OWN
    // background, which is themed, so it follows the toggle for free. Screens
    // already inset their content for it - CLScreen wraps its body in
    // SafeArea(top: false) - so nothing ends up underneath the bar.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    // The overlay style itself is NOT set here. It used to be, once, with dark
    // icons hardcoded - so the dark theme got black status icons on a black
    // tray. It now follows the theme, from the AnnotatedRegion in build() and
    // from AppBarTheme.systemOverlayStyle; see clSystemOverlayStyle.
    _authController = AuthController(appStore);
    _router = buildAppRouter(_authController, _updateController);
    _updateLocationAccount(appStore.state);
    _locationAccountChanges = appStore.onChange.listen(_updateLocationAccount);
    realmAccessRecovery.readToken = ApiClient.instance.readToken;
    realmAccessRecovery.switchBack =
        (token) => EntityApi().switchBackRequest(expectedToken: token);
    realmAccessRecovery.onRecovered = (message) {
      final username = appStore.state.userAuth.user.username;
      _router.go(
          username.isEmpty ? '/' : '/user/${Uri.encodeComponent(username)}');
      CLAlerts.warning(message);
    };
    realmAccessRecovery.onFailure = () => CLAlerts.error(
        "We couldn't switch back to your account. Please try again from the account menu.");
    // Firebase is already initialized in main(); wire FCM now that the router
    // exists so notification taps can deep-link. Fire-and-forget - it caches
    // the token (sent via the fcm-token header) and sets up display/tap
    // handlers. The permission prompt is triggered later, from the logged-in
    // shell, not here.
    PushNotificationService.instance.init(
      onStopLocation: () {
        if (_location.backgroundEnabled) unawaited(_location.setEnabled(false));
      },
    );
    // Carries a live call into the background: the ongoing-call
    // notification, picture-in-picture, and their Hang up / Mute buttons.
    CallBackground.instance.init();
    _authController.resolve();
    _themeController.load();
    unawaited(_navigationAudio.load());
  }

  void _updateLocationAccount(AppState state) {
    final auth = state.userAuth;
    _location.setAccount(auth.auth == true
        ? (auth.user.personalEntityId ?? auth.user.id)
        : null);
  }

  @override
  void dispose() {
    unawaited(_locationAccountChanges.cancel());
    _location.dispose();
    _navigationAudio.dispose();
    _router.dispose();
    _authController.dispose();
    _updateController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ThemeScope(
      notifier: _themeController,
      child: AnimatedBuilder(
        animation: _themeController,
        builder: (context, _) {
          // Rebuilt with the theme, so the system bars change the moment the
          // toggle is flipped. Covers the screens with no AppBar to carry the
          // style themselves - the ones with one get it from AppBarTheme.
          //
          // The controller only ever stores light or dark (never
          // ThemeMode.system), so resolving it here needs no platform lookup.
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: clSystemOverlayStyle(
              _themeController.mode == ThemeMode.dark
                  ? Brightness.dark
                  : Brightness.light,
            ),
            child: StoreProvider<AppState>(
              store: appStore,
              child: MaterialApp.router(
                title: 'Chatterloop',
                // A messenger reachable without a BuildContext, for work that
                // outlives the widget that started it - a media download keeps
                // running after you leave the conversation, and still has to be
                // able to say where it put the file. See clSnack.
                scaffoldMessengerKey: clMessengerKey,
                theme: buildCLTheme(Brightness.light),
                darkTheme: buildCLTheme(Brightness.dark),
                themeMode: _themeController.mode,
                routerConfig: _router,
                // Notices sit OVER the Navigator, not inside any screen, so
                // no tab, sheet or dialog can cover one. See CLAlertHost.
                // The live call floats above every screen (and fills the PiP
                // window); notices float above that, and an update screen
                // above everything.
                //
                // The Actions override reaches every text field in the app,
                // dialogs and sheets included - see _UnfocusOnTapOutside.
                builder: (context, child) => DeviceLocationScope(
                  notifier: _location,
                  child: Actions(
                    actions: <Type, Action<Intent>>{
                      EditableTextTapOutsideIntent: _UnfocusOnTapOutside(),
                    },
                    child: SystemUpdateHost(
                      controller: _updateController,
                      child: CLAlertHost(
                        child: CallOverlayHost(
                          child: MapNavigationAudioScope(
                            notifier: _navigationAudio,
                            child: child ?? const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Tapping anywhere outside a text field lets go of it, closing the keyboard.
///
/// Flutter only does this for a mouse or on desktop: on a phone, a touch
/// outside leaves the field focused and the keyboard up. Overriding the
/// default action changes that for every field at once rather than one
/// `onTapOutside` at a time.
///
/// A field's own controls - a composer's send button, its suggestion list -
/// are not "outside": they sit in a TextFieldTapRegion, so sending does not
/// drop the keyboard between messages.
class _UnfocusOnTapOutside extends Action<EditableTextTapOutsideIntent> {
  @override
  void invoke(EditableTextTapOutsideIntent intent) =>
      intent.focusNode.unfocus();
}
