import 'package:drift/drift.dart';

import '../database.dart';
import '../tables/app_tables.dart';

part 'settings_dao.g.dart';

@DriftAccessor(tables: [AppSettingsTable])
class SettingsDao extends DatabaseAccessor<AppDatabase>
    with _$SettingsDaoMixin {
  SettingsDao(super.db);

  Stream<String?> watchSetting(String key) {
    return (select(appSettingsTable)..where((t) => t.key.equals(key)))
        .watchSingleOrNull()
        .map((row) => row?.valueJson);
  }

  Future<String?> getSetting(String key) async {
    final row = await (select(appSettingsTable)..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.valueJson;
  }

  Future<void> setSetting(String key, String valueJson) async {
    await into(appSettingsTable).insertOnConflictUpdate(
      AppSettingsTableCompanion.insert(key: key, valueJson: valueJson),
    );
  }
}
