import 'package:flutter/material.dart';

import '../models/exercise_record.dart';
import '../models/interval_segment.dart';
import '../models/interval_training.dart';
import '../models/workout_record.dart';
import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../utils/page_transitions.dart';
import '../widgets/empty_state.dart';
import 'interval_training_screen.dart';

/// 已导入训练计划列表页
///
/// 读取 interval_trainings 表展示从 JSON 导入的间歇训练计划，
/// 点击计划后加载其 interval_segments 并启动计时。
/// 训练完成后写入 workout_records / exercise_records，
/// 使主页日历能够显示完成记录。
class IntervalPlanListScreen extends StatefulWidget {
  const IntervalPlanListScreen({super.key});

  @override
  State<IntervalPlanListScreen> createState() => _IntervalPlanListScreenState();
}

class _IntervalPlanListScreenState extends State<IntervalPlanListScreen> {
  final DatabaseService _db = DatabaseService();

  late Future<List<IntervalTraining>> _plansFuture;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() {
      _plansFuture = _db.getIntervalTrainings();
    });
  }

  /// 点击计划：加载段列表并启动计时
  Future<void> _startPlan(IntervalTraining plan) async {
    if (plan.id == null) return;

    final segments = await _db.getIntervalSegments(plan.id!);
    if (!mounted) return;

    if (segments.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该计划没有训练段')),
      );
      return;
    }

    final result = await pushSlideFade<Map<String, dynamic>>(
      context,
      IntervalTrainingScreen(
        trainingName: plan.name,
        segments: segments,
        rounds: plan.rounds,
      ),
    );

    if (result != null && mounted) {
      await _saveTrainingResult(result);
      _reload();
    }
  }

  /// 保存间歇训练结果，使主页日历显示完成记录
  Future<void> _saveTrainingResult(Map<String, dynamic> result) async {
    try {
      final now = DateTime.now();
      final startOfDay = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
      final endOfDay =
          DateTime(now.year, now.month, now.day, 23, 59, 59).millisecondsSinceEpoch;

      final trainingName = result['trainingName'] as String? ?? '间歇训练';
      final rounds = result['rounds'] as int? ?? 0;
      final totalDuration = result['totalDuration'] as int? ?? 0;
      final completed = result['completed'] as bool? ?? false;
      final startedAt =
          result['startedAt'] as int? ?? now.millisecondsSinceEpoch;
      final completedAt =
          result['completedAt'] as int? ?? now.millisecondsSinceEpoch;

      // 复用当天的训练记录，避免主页日历出现重复条目
      WorkoutRecord? workout = await _db.getWorkoutRecordForDate(startOfDay, endOfDay);
      if (workout == null) {
        final id = await _db.insertWorkoutRecord(WorkoutRecord(
          date: startOfDay,
          sportType: 'interval',
          startedAt: startedAt,
        ));
        workout = WorkoutRecord(
          id: id,
          date: startOfDay,
          sportType: 'interval',
          startedAt: startedAt,
        );
      }

      await _db.insertExerciseRecord(ExerciseRecord(
        workoutId: workout.id!,
        exerciseName: trainingName,
        setNumber: 1,
        targetReps: rounds,
        actualReps: rounds,
        targetWeight: 0,
        restDuration: 0,
        createdAt: startedAt,
        exerciseType: 'interval',
        durationMinutes: totalDuration ~/ 60,
        isCompleted: completed,
        intervalRounds: rounds,
      ));

      final updated = WorkoutRecord(
        id: workout.id,
        date: workout.date,
        sportType: 'interval',
        startedAt: workout.startedAt,
        completedAt: completedAt,
        isCompleted: completed,
      );
      await _db.updateWorkoutRecord(updated);

      _db.autoBackup();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('训练已记录：$trainingName $rounds 轮')),
        );
      }
    } catch (e) {
      debugPrint('保存训练计划结果失败: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的计划'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: _reload,
          ),
        ],
      ),
      body: FutureBuilder<List<IntervalTraining>>(
        future: _plansFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('加载失败：${snapshot.error}'));
          }
          final plans = snapshot.data ?? [];
          if (plans.isEmpty) {
            return const EmptyState(
              icon: Icons.playlist_play,
              message: '还没有训练计划，请到「设置」中导入训练计划',
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: plans.length,
            itemBuilder: (context, index) => _buildPlanCard(plans[index]),
          );
        },
      ),
    );
  }

  Widget _buildPlanCard(IntervalTraining plan) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.exerciseSegment.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Center(
                child: Icon(Icons.playlist_play, color: AppColors.exerciseSegment),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    plan.name,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${plan.rounds} 轮 · ${plan.readableDuration}',
                    style: const TextStyle(fontSize: 14, color: AppColors.subtitle),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: () => _startPlan(plan),
              icon: const Icon(Icons.play_arrow),
              label: const Text('开始'),
            ),
          ],
        ),
      ),
    );
  }
}
