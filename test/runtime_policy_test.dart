import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3x/m3x.dart';
import 'package:m3x_geofence/m3x_geofence.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech/models/speech_models.dart';
import 'package:speech/services/runtime_policy.dart';
import 'package:speech/services/speech_native_gateway.dart';
import 'package:speech/speech_engine.dart';

class _StubSpeechNativeGateway implements SpeechNativeGateway {
  @override
  Stream<Map<String, dynamic>> get speechEvents => const Stream.empty();

  @override
  Future<SpeechCapabilities> checkCapabilities() async =>
      const SpeechCapabilities();

  @override
  Future<String> getTinyAsrModelsDir() async => '';

  @override
  Future<bool> openPaios() async => false;

  @override
  Future<bool> openSystemTtsInstall() async => false;

  @override
  Future<bool> openSystemTtsSettings() async => false;

  @override
  Future<bool> openSystemSttSettings({String? locale}) async => false;

  @override
  Future<bool> triggerSttModelDownload(String locale) async => false;

  @override
  Future<bool> openAppSettings() async => false;

  @override
  Future<void> unloadTinyAsrModel() async {}

  @override
  Future<bool> requestMicPermission() async => false;

  @override
  Future<bool> speak({
    required String text,
    required String locale,
    String? voiceName,
    required double rate,
    required double pitch,
    required bool queueFlush,
  }) async =>
      false;

  @override
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    required bool partialResults,
    String backend = 'auto',
    String vadSensitivity = 'balanced',
  }) async =>
      false;

  @override
  Future<bool> stopListening() async => false;

  @override
  Future<bool> cancelListening() async => false;

  @override
  Future<bool> stopSpeaking() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SpeechEngine engine;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    engine = SpeechEngine(
      nativeGateway: _StubSpeechNativeGateway(),
      meshClient: M3xMeshClient(
        localAppId: SpeechEngine.localPackageId,
        enableSimulation: true,
      ),
    );
    await engine.start(skipM3xInit: true);
  });

  tearDown(() {
    engine.dispose();
  });

  test('networkCountryIso RU is blocked and logs geofence_blocked event', () {
    final config = buildRuntimeGeofenceConfig(engine);
    final result = M3xGeofence.evaluate(
      config,
      const M3xGeofenceSignals(networkCountryIso: 'RU'),
    );

    expect(result.isBlocked, isTrue);
    expect(result.matchedCountry, 'RU');
    expect(result.matchedBy, M3xGeofenceSignalSource.network);

    config.onBlocked?.call(result);
    expect(
      engine.logger.logs.any(
        (entry) => entry.toString().contains('geofence_blocked'),
      ),
      isTrue,
    );
  });

  test('ru_UA (network UA, localeCountry UA, localeLanguage ru) is allowed',
      () {
    final config = buildRuntimeGeofenceConfig(engine);
    final result = M3xGeofence.evaluate(
      config,
      const M3xGeofenceSignals(
        networkCountryIso: 'UA',
        localeCountry: 'UA',
        localeLanguage: 'ru',
      ),
    );

    expect(result.isBlocked, isFalse);
    expect(result.matchedCountry, isNull);
    expect(result.matchedBy, isNull);
  });

  test(
      'network UA with localeCountry RU is blocked by strictLocaleCountry with custom copy',
      () {
    final config = buildRuntimeGeofenceConfig(engine);
    final result = M3xGeofence.evaluate(
      config,
      const M3xGeofenceSignals(
        networkCountryIso: 'UA',
        localeCountry: 'RU',
        localeLanguage: 'ru',
      ),
    );

    expect(result.isBlocked, isTrue);
    expect(result.matchedCountry, 'RU');
    expect(result.matchedBy, M3xGeofenceSignalSource.localeCountry);

    final style = config.styleForCountry('RU');
    expect(style, isNotNull);
    expect(style!.actionUri, Uri.parse('https://war.ukraine.ua'));
    final headline = style.titleBuilder?.call(result);
    expect(headline, isNotNull);
    expect(ruLocaleHeadlinesForTest, contains(headline));
    expect(
      style.messageBuilder?.call(result),
      'Мова пристрою (ru-RU) не підтримується (ERR_SPEECH_451). Будь ласка, змініть регіон мови пристрою на Українську.',
    );
  });

  testWidgets('M3xGeofenceGuard renders blocked screen for RU network signal',
      (WidgetTester tester) async {
    final config = buildRuntimeGeofenceConfig(engine);

    await tester.pumpWidget(
      MaterialApp(
        home: M3xGeofenceGuard(
          enabled: true,
          config: config,
          signalsOverride: const M3xGeofenceSignals(networkCountryIso: 'RU'),
          child: const Text('ALLOWED_CHILD'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ALLOWED_CHILD'), findsNothing);
    expect(find.byType(M3xGeofenceBlockedScreen), findsOneWidget);
    expect(find.text(engine.dict.value('geofence_blocked_title')),
        findsOneWidget);
    expect(find.text(engine.dict.value('geofence_blocked_message')),
        findsOneWidget);
  });

  testWidgets('M3xGeofenceGuard allows ru_UA without false-blocking',
      (WidgetTester tester) async {
    final config = buildRuntimeGeofenceConfig(engine);

    await tester.pumpWidget(
      MaterialApp(
        home: M3xGeofenceGuard(
          enabled: true,
          config: config,
          signalsOverride: const M3xGeofenceSignals(
            networkCountryIso: 'UA',
            localeCountry: 'UA',
            localeLanguage: 'ru',
          ),
          child: const Text('ALLOWED_CHILD'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ALLOWED_CHILD'), findsOneWidget);
    expect(find.byType(M3xGeofenceBlockedScreen), findsNothing);
  });

  testWidgets(
      'M3xGeofenceGuard renders custom headline and ERR_SPEECH_451 for RU localeCountry',
      (WidgetTester tester) async {
    final config = buildRuntimeGeofenceConfig(engine);

    await tester.pumpWidget(
      MaterialApp(
        home: M3xGeofenceGuard(
          enabled: true,
          config: config,
          signalsOverride: const M3xGeofenceSignals(
            networkCountryIso: 'UA',
            localeCountry: 'RU',
            localeLanguage: 'ru',
          ),
          child: const Text('ALLOWED_CHILD'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ALLOWED_CHILD'), findsNothing);
    expect(find.byType(M3xGeofenceBlockedScreen), findsOneWidget);
    expect(
      find.text(
        'Мова пристрою (ru-RU) не підтримується (ERR_SPEECH_451). Будь ласка, змініть регіон мови пристрою на Українську.',
      ),
      findsOneWidget,
    );
    expect(
      ruLocaleHeadlinesForTest.any((h) => find.text(h).evaluate().isNotEmpty),
      isTrue,
    );
  });
}
