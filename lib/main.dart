import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jatah/app/app.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/core/db/app_database.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppDatabase.initPlatform();
  final db = await AppDatabase.open();
  final engine = JatahEngine(db);
  final core = Get.put(CoreController(engine), permanent: true);
  await core.loadSettings();
  final onboarded = (await engine.getSetting('onboarding_done')) == 'true';
  if (onboarded) await core.refresh();
  runApp(JatahApp(initialRoute: onboarded ? '/' : '/onboarding'));
}
