import 'package:appflowy/features/agent/application/agent_automation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses the fields Cloud exposes for a scheduled run', () {
    final automation = AgentAutomation.fromJson({
      'id': 'a1',
      'name': '每日汇总',
      'description': '汇总昨日笔记',
      'enabled': true,
      'instruction': '总结昨天的笔记',
      'model_id': 'm1',
      'trigger': {
        'type': 'cron',
        'expr': '0 9 * * *',
        'timezone': 'Asia/Shanghai'
      },
      'session_mode': 'persistent',
      'misfire_policy': 'run_once',
      'overlap_policy': 'queue',
      'limits': {'max_duration_minutes': 30},
      'notify_on_success': false,
      'next_run_at': '2026-11-14T01:00:00Z',
      'last_run_status': 'failed',
      'consecutive_failures': 2,
    });

    expect(automation.id, 'a1');
    expect(automation.name, '每日汇总');
    expect(automation.triggerType, 'cron');
    expect(automation.triggerExpr, '0 9 * * *');
    expect(automation.sessionMode, 'persistent');
    expect(automation.overlapPolicy, 'queue');
    expect(automation.maxDurationMinutes, 30);
    expect(automation.notifyOnSuccess, false);
    expect(automation.lastRunStatus, 'failed');
    expect(automation.consecutiveFailures, 2);
    expect(automation.scheduleLabel, '0 9 * * *');
  });

  test('saves the whole editable record so a toggle can omit the model', () {
    final automation = AgentAutomation.fromJson({
      'id': 'a1',
      'name': '汇总',
      'instruction': '总结',
      'trigger': {'type': 'cron', 'expr': '0 9 * * *', 'timezone': 'UTC'},
      'session_mode': 'per_run',
      'misfire_policy': 'skip',
      'overlap_policy': 'skip',
      'enabled': true,
    });

    final body = automation.toSaveBody(enabledOverride: false);

    expect(body['enabled'], false);
    expect(body['name'], '汇总');
    expect(body['instruction'], '总结');
    expect(body['session_mode'], 'per_run');
    expect(body['trigger'], {
      'type': 'cron',
      'expr': '0 9 * * *',
      'timezone': 'UTC',
    });
    expect(body.containsKey('model'), false);
  });

  test('summarizes common schedules without changing custom cron expressions',
      () {
    String label(String expr) => AgentAutomation(
          id: 'a1',
          name: '项目摘要',
          triggerExpr: expr,
        ).scheduleSummary;
    expect(label('0 8 * * *'), '每天 08:00');
    expect(label('30 * * * *'), '每小时半点');
    expect(label('0 * * * *'), '每小时整点');
    expect(label('15 * * * *'), '每小时第 15 分钟');
    expect(label('60 * * * *'), '60 * * * *');
    expect(label('30 * * * 1-5'), '30 * * * 1-5');
    expect(label('15 17 * * 1-5'), '工作日 17:15');
    expect(label('0 9 * * 5'), '每周五 09:00');
    expect(label('0 8 * * 0'), '每周日 08:00');
    expect(label('0 9 * * 1,3'), '每周一、三 09:00');
    expect(label('0 9 * * 0,1,3'), '每周一、三、日 09:00');
    expect(label('0 9 10 * *'), '每月 10 日 09:00');
    expect(label('5 8 31 * *'), '每月 31 日 08:05');
    expect(label('0 9 32 * *'), '0 9 32 * *');
    expect(label('0 9 10 * 1'), '0 9 10 * 1');
    expect(label('0 0 9 * * *'), '0 0 9 * * *');
  });

  test('labels run statuses and keeps cancellable ones', () {
    final run = AgentAutomationRun.fromJson({
      'id': 'r1',
      'status': 'running',
      'scheduled_at': '2026-11-14T01:00:00Z',
      'started_at': '2026-11-14T01:00:05Z',
      'finished_at': '2026-11-14T01:02:05Z',
    });

    expect(run.statusLabel, '运行中');
    expect(run.cancellable, true);
    expect(run.durationLabel, '2 分 0 秒');
    expect(AgentAutomationRun.labelOf('needs_attention'), '需要处理');
    expect(AgentAutomationRun.labelOf('unknown'), 'unknown');
  });
}
