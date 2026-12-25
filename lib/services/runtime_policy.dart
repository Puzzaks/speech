import 'dart:math';

import 'package:flutter/material.dart';
import 'package:m3x_geofence/m3x_geofence.dart';

import '../speech_engine.dart';

const List<String> _ruLocaleHeadlines = <String>[
  'Мы решили сэкономить время Роскомнадзору и отключили микрофон сами',
  'Режим «Чебурнет» не поддерживается — распознавание речи работает только в свободном мире',
  'Офлайн-движок отказался распознавать, что всё идёт по плану',
  'Синтезатор речи «вне политики». И, как оказалось, вне вашего региона',
  'Speech работает полностью локально, но даже локально слушать это не хочет',
  'Голосовой ассистент решил сохранить молчание во избежание',
  'Наш Whisper отказался импортозамещаться',
  'Приложение временно (навсегда) замолчало в вашем регионе',
];

// Picked once per app launch so rebuilds/rotations never flicker the copy.
final int _sessionHeadlineIndex = Random().nextInt(_ruLocaleHeadlines.length);

/// Exposes the session-stable RU-locale headlines for tests and diagnostics.
@visibleForTesting
List<String> get ruLocaleHeadlinesForTest => _ruLocaleHeadlines;

/// Builds the runtime regional policy configuration for Speech Services.
M3xGeofenceConfig buildRuntimeGeofenceConfig(SpeechEngine engine) {
  final flagHeader = ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: SizedBox(
      width: 84,
      height: 56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: const [
          Expanded(child: ColoredBox(color: Color(0xFF0057B7))),
          Expanded(child: ColoredBox(color: Color(0xFFFFD700))),
        ],
      ),
    ),
  );

  final style = M3xGeofenceCountryStyle(
    backgroundColors: const <Color>[
      Color(0xFF0057B7),
      Color(0xFFFFD700),
    ],
    gradientBegin: Alignment.topCenter,
    gradientEnd: Alignment.bottomCenter,
    accentColor: const Color(0xFFFFD700),
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF0057B7),
      secondary: const Color(0xFFFFD700),
      brightness: Brightness.dark,
    ),
    headerWidget: flagHeader,
    titleBuilder: (M3xGeofenceResult result) {
      if (result.matchedBy == M3xGeofenceSignalSource.localeCountry) {
        return _ruLocaleHeadlines[_sessionHeadlineIndex];
      }
      return null;
    },
    messageBuilder: (M3xGeofenceResult result) {
      if (result.matchedBy == M3xGeofenceSignalSource.localeCountry) {
        return 'Мова пристрою (ru-RU) не підтримується (ERR_SPEECH_451). Будь ласка, змініть регіон мови пристрою на Українську.';
      }
      return null;
    },
    actionUri: Uri.parse('https://war.ukraine.ua'),
  );

  return M3xGeofenceConfig(
    blockedCountries: const <String>{'RU'},
    strictLocaleCountry: true,
    translator: (String key) => engine.dict.value(key),
    countryStyles: <String, M3xGeofenceCountryStyle>{
      'RU': style,
    },
    onBlocked: (M3xGeofenceResult result) {
      engine.logger.log(
        'geofence_blocked',
        'warning',
        'country=${result.matchedCountry ?? 'unknown'}, '
            'signal=${result.matchedBy?.name ?? 'unknown'}',
      );
    },
  );
}
