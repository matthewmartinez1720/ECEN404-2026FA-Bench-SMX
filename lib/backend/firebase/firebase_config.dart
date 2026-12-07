import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

Future initFirebase() async {
  if (kIsWeb) {
    await Firebase.initializeApp(
        options: FirebaseOptions(
            apiKey: "AIzaSyDoBmoUR-WqgdXNWQz-D5iGZKMToeEVdyM",
            authDomain: "bench-smx.firebaseapp.com",
            projectId: "bench-smx",
            storageBucket: "bench-smx.firebasestorage.app",
            messagingSenderId: "681598512466",
            appId: "1:681598512466:web:8504d12cedd90510b9de8b"));
  } else {
    await Firebase.initializeApp();
  }
}
