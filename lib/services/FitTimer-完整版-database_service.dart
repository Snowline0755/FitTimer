import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:io';

import '../models/workout_record.dart';
import '../models/exercise_record.dart';
import '../models/workout_template.dart';
import '../models/template_exercise.dart';
import '../models/interval_training.dart';
import '../models/interval_segment.dart';
import '../models/kegel_record.dart';

class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  static Database? _database;
  static DateTime? _lastBackupTime;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final directory = await getApplicationDocumentsDirectory();
    final path = join(directory.path, 'fittimer.db');
    return await openDatabase(
      path,
      version: 7,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // Fix existing completed workouts where actual_reps/actual_weight were never saved.
      // Backfill from target values so stats show correct data.
      await db.execute('''
        UPDATE exercise_records
        SET actual_reps = target_reps,
            actual_weight = target_weight
        WHERE actual_reps IS NULL
          AND workout_id IN (
            SELECT id FROM workout_records WHERE is_completed = 1
          )
      ''');
    }
    if (oldVersion < 3) {
      // Add cardio support: exercise_type, duration, distance, speed, incline
      await db.execute("ALTER TABLE exercise_records ADD COLUMN exercise_type TEXT DEFAULT 'strength'");
      await db.execute('ALTER TABLE exercise_records ADD COLUMN duration_minutes INTEGER');
      await db.execute('ALTER TABLE exercise_records ADD COLUMN distance_km REAL');
      await db.execute('ALTER TABLE exercise_records ADD COLUMN speed REAL');
      await db.execute('ALTER TABLE exercise_records ADD COLUMN incline REAL');

      // Add cardio support to template_exercises too
      await db.execute("ALTER TABLE template_exercises ADD COLUMN exercise_type TEXT DEFAULT 'strength'");
      await db.execute('ALTER TABLE template_exercises ADD COLUMN duration_minutes INTEGER');
      await db.execute('ALTER TABLE template_exercises ADD COLUMN distance_km REAL');
      await db.execute('ALTER TABLE template_exercises ADD COLUMN speed REAL');
      await db.execute('ALTER TABLE template_exercises ADD COLUMN incline REAL');
    }
    if (oldVersion < 4) {
      // Add is_completed column to track set completion separately from actual values
      await db.execute("ALTER TABLE exercise_records ADD COLUMN is_completed INTEGER DEFAULT 0");
      // Backfill: sets that had actual_reps filled were previously considered completed
      await db.execute('UPDATE exercise_records SET is_completed = 1 WHERE actual_reps IS NOT NULL');
    }
    if (oldVersion < 5) {
      // Add interval training support
      await db.execute('''
        CREATE TABLE interval_trainings (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          rounds INTEGER NOT NULL DEFAULT 1,
          total_duration INTEGER NOT NULL,
          created_at INTEGER NOT NULL
        )
      ''');

      await db.execute('''
        CREATE TABLE interval_segments (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          training_id INTEGER NOT NULL,
          sort_order INTEGER NOT NULL,
          type TEXT NOT NULL,
          duration_sec INTEGER NOT NULL,
          name TEXT,
          FOREIGN KEY (training_id) REFERENCES interval_trainings(id) ON DELETE CASCADE
        )
      ''');

      // Add interval fields to exercise_records
      await db.execute('ALTER TABLE exercise_records ADD COLUMN interval_id INTEGER');
      await db.execute('ALTER TABLE exercise_records ADD COLUMN interval_rounds INTEGER');

      // Add interval fields to template_exercises
      await db.execute('ALTER TABLE template_exercises ADD COLUMN interval_rounds INTEGER');
    }
    if (oldVersion < 6) {
      // Ensure template_exercises has interval_rounds column
      // (it was missing from _onCreate in v5, so DBs created at v5 lack it)
      try {
        await db.execute('ALTER TABLE template_exercises ADD COLUMN interval_rounds INTEGER');
      } catch (_) {
        // Column may already exist from v4->v5 migration; ignore
      }
    }
    if (oldVersion < 7) {
      // Add kegel_records table for Kegel exercise
      await db.execute("CREATE TABLE IF NOT EXISTS kegel_records (id INTEGER PRIMARY KEY AUTOINCREMENT, date INTEGER NOT NULL, total_sets INTEGER NOT NULL, completed_sets INTEGER NOT NULL, created_at INTEGER NOT NULL)");
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE workout_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date INTEGER NOT NULL,
        sport_type TEXT NOT NULL,
        started_at INTEGER NOT NULL,
        completed_at INTEGER,
        is_completed INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE exercise_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        workout_id INTEGER NOT NULL,
        exercise_name TEXT NOT NULL,
        set_number INTEGER NOT NULL,
        target_reps INTEGER NOT NULL,
        actual_reps INTEGER,
        target_weight REAL NOT NULL,
        actual_weight REAL,
        rest_duration INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        exercise_type TEXT DEFAULT 'strength',
        duration_minutes INTEGER,
        distance_km REAL,
        speed REAL,
        incline REAL,
        is_completed INTEGER DEFAULT 0,
        interval_id INTEGER,
        interval_rounds INTEGER,
        FOREIGN KEY (workout_id) REFERENCES workout_records(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE workout_templates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE template_exercises (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        template_id INTEGER NOT NULL,
        exercise_name TEXT NOT NULL,
        target_sets INTEGER NOT NULL,
        target_reps INTEGER NOT NULL,
        target_weight REAL NOT NULL,
        rest_duration INTEGER NOT NULL,
        sort_order INTEGER NOT NULL,
        exercise_type TEXT DEFAULT 'strength',
        duration_minutes INTEGER,
        distance_km REAL,
        speed REAL,
        incline REAL,
        interval_rounds INTEGER,
        FOREIGN KEY (template_id) REFERENCES workout_templates(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE interval_trainings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        rounds INTEGER NOT NULL DEFAULT 1,
        total_duration INTEGER NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE interval_segments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        training_id INTEGER NOT NULL,
        sort_order INTEGER NOT NULL,
        type TEXT NOT NULL,
        duration_sec INTEGER NOT NULL,
        name TEXT,
        FOREIGN KEY (training_id) REFERENCES interval_trainings(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE kegel_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date INTEGER NOT NULL,
        total_sets INTEGER NOT NULL,
        completed_sets INTEGER NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
  }

  // ==================== WorkoutRecord CRUD ====================

  Future<int> insertWorkoutRecord(WorkoutRecord record) async {
    final db = await database;
    return await db.insert('workout_records', record.toMap()..remove('id'));
  }

  Future<List<WorkoutRecord>> getWorkoutRecords() async {
    final db = await database;
    final maps = await db.query('workout_records', orderBy: 'date DESC');
    return maps.map((m) => WorkoutRecord.fromMap(m)).toList();
  }

  Future<WorkoutRecord?> getWorkoutRecordForDate(int startOfDay, int endOfDay) async {
    final db = await database;
    final maps = await db.query(
      'workout_records',
      where: 'date >= ? AND date <= ?',
      whereArgs: [startOfDay, endOfDay],
      orderBy: 'date DESC',
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return WorkoutRecord.fromMap(maps.first);
  }

  Future<bool> hasCompletedWorkoutForDate(int startOfDay, int endOfDay) async {
    final db = await database;
    final maps = await db.query(
      'workout_records',
      where: 'date >= ? AND date <= ? AND is_completed = 1',
      whereArgs: [startOfDay, endOfDay],
      limit: 1,
    );
    return maps.isNotEmpty;
  }

  Future<List<WorkoutRecord>> getWorkoutRecordsByDateRange(
      int startDate, int endDate) async {
    final db = await database;
    final maps = await db.query(
      'workout_records',
      where: 'date >= ? AND date <= ?',
      whereArgs: [startDate, endDate],
      orderBy: 'date DESC',
    );
    return maps.map((m) => WorkoutRecord.fromMap(m)).toList();
  }

  Future<WorkoutRecord?> getWorkoutRecord(int id) async {
    final db = await database;
    final maps = await db.query(
      'workout_records',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    return WorkoutRecord.fromMap(maps.first);
  }

  Future<int> updateWorkoutRecord(WorkoutRecord record) async {
    final db = await database;
    return await db.update(
      'workout_records',
      record.toMap(),
      where: 'id = ?',
      whereArgs: [record.id],
    );
  }

  Future<int> deleteWorkoutRecord(int id) async {
    final db = await database;
    return await db.delete(
      'workout_records',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ==================== ExerciseRecord CRUD ====================

  Future<int> insertExerciseRecord(ExerciseRecord record) async {
    final db = await database;
    return await db.insert('exercise_records', record.toMap()..remove('id'));
  }

  Future<List<ExerciseRecord>> getExerciseRecordsForWorkout(
      int workoutId) async {
    final db = await database;
    final maps = await db.query(
      'exercise_records',
      where: 'workout_id = ?',
      whereArgs: [workoutId],
      orderBy: 'set_number ASC',
    );
    return maps.map((m) => ExerciseRecord.fromMap(m)).toList();
  }

  Future<int> updateExerciseRecord(ExerciseRecord record) async {
    final db = await database;
    return await db.update(
      'exercise_records',
      record.toMap(),
      where: 'id = ?',
      whereArgs: [record.id],
    );
  }

  Future<int> deleteExerciseRecord(int id) async {
    final db = await database;
    return await db.delete(
      'exercise_records',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteExerciseRecordsForWorkout(int workoutId) async {
    final db = await database;
    return await db.delete(
      'exercise_records',
      where: 'workout_id = ?',
      whereArgs: [workoutId],
    );
  }

  // ==================== WorkoutTemplate CRUD ====================

  Future<int> insertTemplate(WorkoutTemplate template) async {
    final db = await database;
    return await db.insert('workout_templates', template.toMap()..remove('id'));
  }

  Future<List<WorkoutTemplate>> getTemplates() async {
    final db = await database;
    final maps = await db.query('workout_templates', orderBy: 'created_at DESC');
    return maps.map((m) => WorkoutTemplate.fromMap(m)).toList();
  }

  Future<WorkoutTemplate?> getTemplate(int id) async {
    final db = await database;
    final maps = await db.query(
      'workout_templates',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    return WorkoutTemplate.fromMap(maps.first);
  }

  Future<int> updateTemplate(WorkoutTemplate template) async {
    final db = await database;
    return await db.update(
      'workout_templates',
      template.toMap(),
      where: 'id = ?',
      whereArgs: [template.id],
    );
  }

  Future<int> deleteTemplate(int id) async {
    final db = await database;
    // Delete associated template exercises first
    await db.delete(
      'template_exercises',
      where: 'template_id = ?',
      whereArgs: [id],
    );
    return await db.delete(
      'workout_templates',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ==================== TemplateExercise CRUD ====================

  Future<int> insertTemplateExercise(TemplateExercise exercise) async {
    final db = await database;
    return await db.insert(
        'template_exercises', exercise.toMap()..remove('id'));
  }

  Future<List<TemplateExercise>> getTemplateExercises(int templateId) async {
    final db = await database;
    final maps = await db.query(
      'template_exercises',
      where: 'template_id = ?',
      whereArgs: [templateId],
      orderBy: 'sort_order ASC',
    );
    return maps.map((m) => TemplateExercise.fromMap(m)).toList();
  }

  Future<int> updateTemplateExercise(TemplateExercise exercise) async {
    final db = await database;
    return await db.update(
      'template_exercises',
      exercise.toMap(),
      where: 'id = ?',
      whereArgs: [exercise.id],
    );
  }

  Future<int> deleteTemplateExercise(int id) async {
    final db = await database;
    return await db.delete(
      'template_exercises',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteTemplateExercisesForTemplate(int templateId) async {
    final db = await database;
    return await db.delete(
      'template_exercises',
      where: 'template_id = ?',
      whereArgs: [templateId],
    );
  }

  // ==================== IntervalTraining CRUD ====================

  Future<int> insertIntervalTraining(IntervalTraining training) async {
    final db = await database;
    return await db.insert('interval_trainings', training.toMap()..remove('id'));
  }

  Future<List<IntervalTraining>> getIntervalTrainings() async {
    final db = await database;
    final maps = await db.query('interval_trainings', orderBy: 'created_at DESC');
    return maps.map((m) => IntervalTraining.fromMap(m)).toList();
  }

  Future<IntervalTraining?> getIntervalTraining(int id) async {
    final db = await database;
    final maps = await db.query(
      'interval_trainings',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    return IntervalTraining.fromMap(maps.first);
  }

  Future<int> updateIntervalTraining(IntervalTraining training) async {
    final db = await database;
    return await db.update(
      'interval_trainings',
      training.toMap(),
      where: 'id = ?',
      whereArgs: [training.id],
    );
  }

  Future<int> deleteIntervalTraining(int id) async {
    final db = await database;
    // Delete associated segments first
    await db.delete(
      'interval_segments',
      where: 'training_id = ?',
      whereArgs: [id],
    );
    return await db.delete(
      'interval_trainings',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ==================== IntervalSegment CRUD ====================

  Future<int> insertIntervalSegment(IntervalSegment segment) async {
    final db = await database;
    return await db.insert('interval_segments', segment.toMap()..remove('id'));
  }

  Future<List<IntervalSegment>> getIntervalSegments(int trainingId) async {
    final db = await database;
    final maps = await db.query(
      'interval_segments',
      where: 'training_id = ?',
      whereArgs: [trainingId],
      orderBy: 'sort_order ASC',
    );
    return maps.map((m) => IntervalSegment.fromMap(m)).toList();
  }

  Future<int> updateIntervalSegment(IntervalSegment segment) async {
    final db = await database;
    return await db.update(
      'interval_segments',
      segment.toMap(),
      where: 'id = ?',
      whereArgs: [segment.id],
    );
  }

  Future<int> deleteIntervalSegment(int id) async {
    final db = await database;
    return await db.delete(
      'interval_segments',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteIntervalSegmentsForTraining(int trainingId) async {
    final db = await database;
    return await db.delete(
      'interval_segments',
      where: 'training_id = ?',
      whereArgs: [trainingId],
    );
  }

  Future<int> updateIntervalSegmentsOrder(int trainingId, List<IntervalSegment> segments) async {
    final db = await database;
    int count = 0;
    for (int i = 0; i < segments.length; i++) {
      final segment = segments[i].copyWith(sortOrder: i, trainingId: trainingId);
      if (segment.id != null) {
        await db.update(
          'interval_segments',
          segment.toMap(),
          where: 'id = ?',
          whereArgs: [segment.id],
        );
        count++;
      } else {
        await db.insert('interval_segments', segment.toMap()..remove('id'));
        count++;
      }
    }
    return count;
  }

  // ==================== Settings ====================

  Future<String?> getSetting(String key) async {
    final db = await database;
    final maps = await db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
    );
    if (maps.isEmpty) return null;
    return maps.first['value'] as String;
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, String>> getAllSettings() async {
    final db = await database;
    final maps = await db.query('settings');
    return {for (var m in maps) m['key'] as String: m['value'] as String};
  }

  // ==================== Export / Import ====================

  Future<Map<String, dynamic>> exportAllData() async {
    final db = await database;

    final workoutMaps = await db.query('workout_records');
    final exerciseMaps = await db.query('exercise_records');
    final templateMaps = await db.query('workout_templates');
    final templateExerciseMaps = await db.query('template_exercises');
    final intervalTrainingMaps = await db.query('interval_trainings');
    final intervalSegmentMaps = await db.query('interval_segments');
    final kegelMaps = await db.query('kegel_records');
    final settingsMaps = await db.query('settings');

    return {
      'workout_records': workoutMaps,
      'exercise_records': exerciseMaps,
      'workout_templates': templateMaps,
      'template_exercises': templateExerciseMaps,
      'interval_trainings': intervalTrainingMaps,
      'interval_segments': intervalSegmentMaps,
      'kegel_records': kegelMaps,
      'settings': settingsMaps,
      'exported_at': DateTime.now().millisecondsSinceEpoch,
    };
  }

  Future<void> importData(Map<String, dynamic> data) async {
    final db = await database;

    await db.transaction((txn) async {
      // Clear existing data
      await txn.delete('interval_segments');
      await txn.delete('interval_trainings');
      await txn.delete('exercise_records');
      await txn.delete('workout_records');
      await txn.delete('template_exercises');
      await txn.delete('workout_templates');
      await txn.delete('kegel_records');
      await txn.delete('settings');

      // Import workout records
      if (data['workout_records'] != null) {
        for (var record in data['workout_records'] as List) {
          await txn.insert('workout_records', Map<String, dynamic>.from(record as Map));
        }
      }

      // Import exercise records
      if (data['exercise_records'] != null) {
        for (var record in data['exercise_records'] as List) {
          final map = Map<String, dynamic>.from(record as Map);
          // 兼容旧版备份：没有 is_completed 字段时，根据 actual_reps 推断
          if (!map.containsKey('is_completed') || map['is_completed'] == null) {
            map['is_completed'] = map['actual_reps'] != null ? 1 : 0;
          }
          await txn.insert('exercise_records', map);
        }
      }

      // Import workout templates
      if (data['workout_templates'] != null) {
        for (var record in data['workout_templates'] as List) {
          await txn.insert('workout_templates', Map<String, dynamic>.from(record as Map));
        }
      }

      // Import template exercises
      if (data['template_exercises'] != null) {
        for (var record in data['template_exercises'] as List) {
          await txn.insert('template_exercises', Map<String, dynamic>.from(record as Map));
        }
      }

      // Import interval trainings
      if (data['interval_trainings'] != null) {
        for (var record in data['interval_trainings'] as List) {
          await txn.insert('interval_trainings', Map<String, dynamic>.from(record as Map));
        }
      }

      // Import interval segments
      if (data['interval_segments'] != null) {
        for (var record in data['interval_segments'] as List) {
          await txn.insert('interval_segments', Map<String, dynamic>.from(record as Map));
        }
      }

      // Import kegel records
      if (data['kegel_records'] != null) {
        for (var record in data['kegel_records'] as List) {
          await txn.insert('kegel_records', Map<String, dynamic>.from(record as Map));
        }
      }

      // Import settings
      if (data['settings'] != null) {
        for (var record in data['settings'] as List) {
          await txn.insert('settings', Map<String, dynamic>.from(record as Map));
        }
      }
    });
  }

  /// 追加式导入训练计划（仅写 interval_trainings / interval_segments 两张表）
  ///
  /// 与 [importData] 不同，本方法不会删除 workout_records、exercise_records、
  /// workout_templates、template_exercises、kegel_records、settings 等表，
  /// 因此不会破坏既有训练记录与设置。
  ///
  /// [mode] 取值：
  ///  - 'replace'：先清空两张 interval 表再写入（用新计划替换旧计划）
  ///  - 'append' ：保留现有 interval 数据，仅追加（默认）
  ///
  /// 通过 idMap 重映射 training_id，避免传入 id 与现有数据主键冲突。
  /// 返回实际写入的 interval_trainings 记录数。
  Future<int> importIntervalPlans(
    Map<String, dynamic> data, {
    String mode = 'append',
  }) async {
    final db = await database;
    final rawTrainings = data['interval_trainings'] as List? ?? [];
    final rawSegments = data['interval_segments'] as List? ?? [];

    int inserted = 0;
    await db.transaction((txn) async {
      if (mode == 'replace') {
        await txn.delete('interval_segments');
        await txn.delete('interval_trainings');
      }

      // oldId -> newId，用于重映射 segment.training_id
      final Map<int, int> idMap = {};

      for (var record in rawTrainings) {
        final map = Map<String, dynamic>.from(record as Map);
        final oldId = map['id'] is int ? map['id'] as int : null;
        map.remove('id'); // 让数据库自增生成新主键，避免冲突
        final newId = await txn.insert('interval_trainings', map);
        if (oldId != null) idMap[oldId] = newId;
        inserted++;
      }

      for (var record in rawSegments) {
        final map = Map<String, dynamic>.from(record as Map);
        map.remove('id'); // 同上，避免主键冲突
        final oldTrainingId = map['training_id'] is int
            ? map['training_id'] as int
            : null;
        final newTrainingId = oldTrainingId != null ? idMap[oldTrainingId] : null;
        if (newTrainingId == null) {
          // 该 segment 对应的 training 未随本次导入写入，跳过以免产生孤儿记录
          continue;
        }
        map['training_id'] = newTrainingId;
        await txn.insert('interval_segments', map);
      }
    });

    return inserted;
  }

  // ==================== Auto Backup ====================

  /// 自动备份到应用外部存储
  /// 比较记录数决定是否需要更新备份
  /// [forceSkipDebounce] 为 true 时跳过防抖检查（启动时调用）
  Future<void> autoBackup({bool forceSkipDebounce = false}) async {
    // 防抖：2 秒内不重复触发
    if (!forceSkipDebounce && _lastBackupTime != null) {
      final elapsed = DateTime.now().difference(_lastBackupTime!).inSeconds;
      if (elapsed < 2) {
        debugPrint('[AutoBackup] 防抖：${elapsed}秒前刚备份过，跳过');
        return;
      }
    }

    try {
      debugPrint('[AutoBackup] ===== 开始自动备份检查 =====');
      _lastBackupTime = DateTime.now();
      final db = await database;

      // 统计当前记录数
      final workoutCount = Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM workout_records'),
      ) ?? 0;
      final exerciseCount = Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM exercise_records'),
      ) ?? 0;
      debugPrint('[AutoBackup] 当前记录数: workout=$workoutCount, exercise=$exerciseCount');

      // 没有记录就不备份
      if (workoutCount == 0) {
        debugPrint('[AutoBackup] 无训练记录，跳过备份');
        return;
      }

      // 优先使用用户设置的导出路径，否则使用默认的应用外部存储目录
      String backupPath;
      final customPath = await getSetting('export_path');
      if (customPath != null && customPath.isNotEmpty) {
        backupPath = customPath;
        debugPrint('[AutoBackup] 使用用户设置的导出路径: $backupPath');
      } else {
        final extDir = await getExternalStorageDirectory();
        debugPrint('[AutoBackup] getExternalStorageDirectory() 返回: ${extDir?.path ?? "null"}');
        if (extDir == null) {
          debugPrint('[AutoBackup] ⚠️ 外部存储目录为 null，无法备份');
          return;
        }
        backupPath = '${extDir.path}/backups';
      }
      final backupDir = Directory(backupPath);
      if (!await backupDir.exists()) {
        await backupDir.create(recursive: true);
        debugPrint('[AutoBackup] 已创建备份目录: ${backupDir.path}');
      } else {
        debugPrint('[AutoBackup] 备份目录已存在: ${backupDir.path}');
      }

      // 检查上次备份的记录数
      final metaFile = File('${backupDir.path}/backup_meta.txt');
      int lastWorkoutCount = 0;
      int lastExerciseCount = 0;
      if (await metaFile.exists()) {
        try {
          final meta = await metaFile.readAsString();
          final parts = meta.split(',');
          lastWorkoutCount = int.tryParse(parts[0]) ?? 0;
          lastExerciseCount = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 0;
          debugPrint('[AutoBackup] 上次备份记录数: workout=$lastWorkoutCount, exercise=$lastExerciseCount');
        } catch (e) {
          debugPrint('[AutoBackup] ⚠️ 读取 meta 文件失败: $e');
        }
      } else {
        debugPrint('[AutoBackup] meta 文件不存在（首次备份）');
      }

      // 记录数没变化就跳过
      if (workoutCount == lastWorkoutCount && exerciseCount == lastExerciseCount) {
        debugPrint('[AutoBackup] 记录数未变化，跳过备份');
        return;
      }
      debugPrint('[AutoBackup] 检测到记录变化，开始导出...');

      // 导出数据
      final data = await exportAllData();
      final jsonStr = const JsonEncoder.withIndent('  ').convert(data);
      final now = DateTime.now();
      final fileName = 'fittimer_backup_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}.json';
      final file = File('${backupDir.path}/$fileName');
      await file.writeAsString(jsonStr, encoding: utf8);
      debugPrint('[AutoBackup] ✅ 备份成功: ${file.path} (${jsonStr.length} 字节)');

      // 更新 meta
      await metaFile.writeAsString('$workoutCount,$exerciseCount');

      // 清理旧备份，只保留最新 5 个
      final backups = await backupDir
          .list()
          .where((f) => f.path.contains('fittimer_backup_') && f.path.endsWith('.json'))
          .toList();
      if (backups.length > 5) {
        backups.sort((a, b) => a.path.compareTo(b.path));
        for (int i = 0; i < backups.length - 5; i++) {
          await backups[i].delete();
        }
        debugPrint('[AutoBackup] 清理旧备份，保留最新 5 个');
      }
    } catch (e, stackTrace) {
      debugPrint('[AutoBackup] ❌ 自动备份异常: $e');
      debugPrint('[AutoBackup] 堆栈: $stackTrace');
    }
  }

  // ==================== Utility ====================

  Future<void> close() async {
    final db = await database;
    await db.close();
    _database = null;
  }

  // ==================== KegelRecord CRUD ====================

  Future<int> insertKegelRecord(KegelRecord record) async {
    final db = await database;
    return await db.insert('kegel_records', record.toMap()..remove('id'));
  }

  Future<List<KegelRecord>> getKegelRecordsByDateRange(int startMs, int endMs) async {
    final db = await database;
    final maps = await db.query(
      'kegel_records',
      where: 'date >= ? AND date <= ?',
      whereArgs: [startMs, endMs],
      orderBy: 'created_at DESC',
    );
    return maps.map((m) => KegelRecord.fromMap(m)).toList();
  }

  /// Get today's count (sum of completed_sets)
  Future<int> getKegelTodayCount() async {
    final now = DateTime.now();
    final startOfDay = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final endOfDay = startOfDay + 86400000 - 1;
    final records = await getKegelRecordsByDateRange(startOfDay, endOfDay);
    return records.fold<int>(0, (sum, r) => sum + r.completedSets);
  }

  /// Get this week's count (sum of completed_sets, Mon-Sun)
  Future<int> getKegelWeekCount() async {
    final now = DateTime.now();
    final weekday = now.weekday;
    final startOfWeek = DateTime(now.year, now.month, now.day - weekday + 1).millisecondsSinceEpoch;
    final endOfWeek = DateTime(now.year, now.month, now.day + (7 - weekday), 23, 59, 59).millisecondsSinceEpoch;
    final records = await getKegelRecordsByDateRange(startOfWeek, endOfWeek);
    return records.fold<int>(0, (sum, r) => sum + r.completedSets);
  }

  Future<void> deleteKegelRecord(int id) async {
    final db = await database;
    await db.delete('kegel_records', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteDatabase() async {
    final directory = await getApplicationDocumentsDirectory();
    final path = join(directory.path, 'fittimer.db');
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
    _database = null;
  }
}
