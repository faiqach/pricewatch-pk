// File generated manually from google-services.json values.
// ignore_for_file: type=lint

import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for macOS.',
        );
      case TargetPlatform.windows:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for Windows.',
        );
      case TargetPlatform.linux:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for Linux.',
        );
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyAu37FerwdIFEAR_2kmlWuJ_b0Qjg3Yhro',
    appId: '1:340626626480:android:76dda9fc6f1291852ce875',
    messagingSenderId: '340626626480',
    projectId: 'pricewatch-pk-baa7f',
    databaseURL: 'https://pricewatch-pk-baa7f-default-rtdb.asia-southeast1.firebasedatabase.app',
    storageBucket: 'pricewatch-pk-baa7f.firebasestorage.app',
  );
  // Web config — you must register a Web App in Firebase Console and
  // replace these placeholder values with the actual ones.
  // Go to: Firebase Console → Project Settings → General → Your apps → Add app (Web)

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyAclrlLj48UyZ81pVQk4iAwBod804fQyeo',
    appId: '1:340626626480:web:3065c059832a1d0f2ce875',
    messagingSenderId: '340626626480',
    projectId: 'pricewatch-pk-baa7f',
    authDomain: 'pricewatch-pk-baa7f.firebaseapp.com',
    databaseURL: 'https://pricewatch-pk-baa7f-default-rtdb.asia-southeast1.firebasedatabase.app',
    storageBucket: 'pricewatch-pk-baa7f.firebasestorage.app',
    measurementId: 'G-VSX78SV2SD',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyAzSS5Jbbd3eUzXo8OqDdWTu88-1AK5CJQ',
    appId: '1:340626626480:ios:eead0c18b7f0fa7b2ce875',
    messagingSenderId: '340626626480',
    projectId: 'pricewatch-pk-baa7f',
    databaseURL: 'https://pricewatch-pk-baa7f-default-rtdb.asia-southeast1.firebasedatabase.app',
    storageBucket: 'pricewatch-pk-baa7f.firebasestorage.app',
    iosBundleId: 'com.pricewatchpk.app',
  );
}
