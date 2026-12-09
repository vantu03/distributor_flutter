// Copyright (c) 2026 Van Tu
// SPDX-License-Identifier: MIT

import 'package:distributor_flutter_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('renders Material 3 updater dashboard cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const DistributorExampleApp());
    await tester.pump();

    expect(find.text('distributor_flutter'), findsOneWidget);
    expect(find.text('Installation & Startup Lifecycle'), findsOneWidget);
    expect(find.text('Update Source'), findsOneWidget);
    expect(find.text('Update Workflow'), findsOneWidget);
    expect(find.textContaining('Diagnostic Logs'), findsOneWidget);
    expect(find.text('Check for Updates'), findsOneWidget);
    expect(find.text('Apply & Restart'), findsOneWidget);
    expect(find.text('Apply & Exit'), findsOneWidget);
  });
}
