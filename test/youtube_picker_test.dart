import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/youtube_search.dart';
import 'package:starloom/widgets/youtube_picker.dart';

void main() {
  testWidgets('search, pick, and paste a link', (tester) async {
    final picked = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: YouTubePicker(
            search: (q) async => const YtSearch([
              YtVideo(id: 'dQw4w9WgXcQ', title: 'Never Gonna Give You Up', channel: 'Rick Astley', thumb: 'https://i.ytimg.com/x.jpg', durationMs: 213000),
            ]),
            onPick: (url) async {
              picked.add(url);
              return (error: null, note: null);
            },
          ),
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField), 'never gonna');
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Never Gonna Give You Up'), findsOneWidget);
    expect(find.text('Rick Astley  ·  3:33'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await tester.pump(const Duration(seconds: 1));
    expect(picked, ['https://www.youtube.com/watch?v=dQw4w9WgXcQ']);
    expect(find.text('Added to the queue.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'https://youtu.be/aaaaaaaaaaa');
    await tester.pump();
    expect(find.text('From the link you pasted'), findsOneWidget);
    expect(find.text('Search YouTube'), findsNothing);
    await tester.tap(find.text('Add'));
    await tester.pump(const Duration(seconds: 1));
    expect(picked.last, 'https://youtu.be/aaaaaaaaaaa');
  });

  testWidgets('no key: guests are told to use Open YouTube', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: YouTubePicker(search: (q) async => const YtSearch([], needKey: true), onPick: (_) async => (error: null, note: null)),
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField), 'song');
    await tester.tap(find.text('Search YouTube'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('isn\'t turned on at the host'), findsOneWidget);
    expect(find.text('Turn on YouTube search'), findsNothing);
  });
}
