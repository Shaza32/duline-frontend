import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:planning_app/models/family_task.dart';
import 'package:planning_app/models/task_deadline.dart';
import 'package:planning_app/services/api_client.dart';
import 'package:planning_app/services/task_api.dart';
import 'package:planning_app/state/auth_state.dart';

const task = {
  'id': 42,
  'title': 'Task',
  'createdById': 1,
  'createdAt': '2026-12-01T10:00:00',
};

void main() {
  test('absolute deadlines take precedence and display in the device zone', () {
    final instant = DateTime.utc(2026, 12, 4, 17);
    final parsed = FamilyTask.fromJson({
      ...task,
      'dueDate': '2026-12-04T22:30:00',
      'dueDateUtc': '2026-12-04T22:30:00+05:30',
    });

    expect(parsed.dueDateUtc, instant);
    expect(parsed.dueDate, instant.toLocal());
    expect(parsed.dueDate!.isUtc, isFalse);
  });

  test('legacy-only deadlines retain their wall-clock interpretation', () {
    final parsed = FamilyTask.fromJson({
      ...task,
      'dueDate': '2026-12-04T18:00:00',
    });
    expect(parsed.dueDateUtc, isNull);
    expect(parsed.dueDate, DateTime(2026, 12, 4, 18));
  });

  test('an absolute deadline without any offset is rejected', () {
    expect(
      () => FamilyTask.fromJson({...task, 'dueDateUtc': '2026-12-04T18:00:00'}),
      throwsFormatException,
    );
  });

  test('invalid absolute deadline dates and offsets do not normalize', () {
    for (final value in [
      '2026-02-31T12:00:00Z',
      '2026-01-01T24:00:00Z',
      '2026-01-01T12:00:00+01:60',
      '2026-01-01T12:00:00+19:00',
      '9999-12-31T23:59:59-01:00',
    ]) {
      expect(
        () => parseAbsoluteDeadline(value),
        throwsFormatException,
        reason: value,
      );
    }
    expect(
      parseAbsoluteDeadline('2026-07-04T18:00:00.123456789+05:45'),
      DateTime.utc(2026, 7, 4, 12, 15, 0, 123, 456),
    );
  });

  test(
    'UTC tasks display their instant even when constructed with a different wall clock',
    () {
      final instant = DateTime.utc(2026, 12, 4, 17);
      final entry = FamilyTask(
        id: '42',
        title: 'Task',
        createdById: '1',
        createdAt: instant,
        dueDate: DateTime(2026, 12, 4, 23),
        dueDateUtc: instant,
      );
      expect(entry.dueDate, instant.toLocal());
      expect(FamilyTask.fromJson(entry.toJson()).dueDateUtc, instant);
    },
  );

  test('same wall time resolves to different instants across device zones', () {
    final wall = DateTime.utc(2026, 7, 4, 18);
    expect(
      resolveLocalDeadline(wall, offsetAt: (_) => const Duration(hours: -4)),
      [DateTime.utc(2026, 7, 4, 22)],
    );
    expect(
      resolveLocalDeadline(
        wall,
        offsetAt: (_) => const Duration(hours: 5, minutes: 45),
      ),
      [DateTime.utc(2026, 7, 4, 12, 15)],
    );
  });

  test('spring-forward local times that do not exist have no instant', () {
    final transition = DateTime.utc(2026, 3, 29, 1);
    Duration offset(DateTime utc) =>
        Duration(hours: utc.isBefore(transition) ? 1 : 2);
    expect(
      resolveLocalDeadline(DateTime.utc(2026, 3, 29, 2, 30), offsetAt: offset),
      isEmpty,
    );
    expect(
      resolveLocalDeadline(DateTime.utc(2026, 3, 29, 3, 30), offsetAt: offset),
      [DateTime.utc(2026, 3, 29, 1, 30)],
    );
  });

  test(
    'a fall-back overlap returns both occurrences in chronological order',
    () {
      final transition = DateTime.utc(2026, 10, 25, 1);
      Duration offset(DateTime utc) =>
          Duration(hours: utc.isBefore(transition) ? 2 : 1);
      expect(
        resolveLocalDeadline(
          DateTime.utc(2026, 10, 25, 2, 30),
          offsetAt: offset,
        ),
        [DateTime.utc(2026, 10, 25, 0, 30), DateTime.utc(2026, 10, 25, 1, 30)],
      );
    },
  );

  test(
    'task creation sends both deadline fields and the selected local offset',
    () async {
      final auth = AuthState();
      addTearDown(auth.dispose);
      final local = DateTime(2026, 7, 4, 18, 30);
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(request.method, 'POST');
        expect(body['dueDate'], local.toIso8601String());
        expect(body['dueDateUtc'], local.toUtc().toIso8601String());
        expect(body['dueDateOffsetSeconds'], local.timeZoneOffset.inSeconds);
        return http.Response(jsonEncode(task), 201);
      });
      addTearDown(client.close);

      final api = TaskApi(
        client: ApiClient(auth: auth, client: client),
      );
      await api.createTask(groupId: 7, title: 'Task', dueDate: local);
    },
  );

  test(
    'task update distinguishes preserving, removing and replacing a deadline',
    () async {
      final auth = AuthState();
      addTearDown(auth.dispose);
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        expect(request.method, 'PUT');
        expect(request.url.path, '/api/tasks/42');
        expect(request.url.queryParameters['groupId'], '7');
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode(task), 200);
      });
      addTearDown(client.close);
      final api = TaskApi(
        client: ApiClient(auth: auth, client: client),
      );
      final changed = DateTime.utc(2026, 7, 4, 18);
      await api.updateTask(
        groupId: 7,
        taskId: 42,
        title: 'Task',
        changeDeadline: false,
      );
      await api.updateTask(
        groupId: 7,
        taskId: 42,
        title: 'Task',
        changeDeadline: true,
      );
      await api.updateTask(
        groupId: 7,
        taskId: 42,
        title: 'Task',
        changeDeadline: true,
        dueDate: changed,
      );

      expect(bodies[0], {'title': 'Task'});
      expect(bodies[1], {
        'title': 'Task',
        'dueDate': null,
        'dueDateUtc': null,
        'dueDateOffsetSeconds': null,
      });
      expect(bodies[2]['dueDateUtc'], changed.toIso8601String());
      expect(bodies[2]['dueDate'], changed.toLocal().toIso8601String());
    },
  );
}
