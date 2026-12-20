import 'dart:convert';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/presentation/drawing/drawing_pad.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';

void main() {
  test('pressão e inclinação mudam a largura e sobrevivem à codificação',(){
    InkStroke dot(double pressure,double tilt) => InkStroke('a','pen',0xff112233,8,[
      InkPoint(const Offset(50,60),pressure,tilt,0.7)]);
    final light=dot(0.1,0), heavy=dot(0.9,0), tilted=dot(0.9,0.8);
    expect(light.bounds.width,lessThan(heavy.bounds.width));
    expect(heavy.bounds.width,lessThan(tilted.bounds.width));
    final decoded=InkStroke.read(tilted.attributes);
    expect(decoded.points.single.tilt,closeTo(0.8,0.00001));
    expect(decoded.points.single.pressure,closeTo(0.9,0.00001));
    expect(decoded.points.single.orientation,closeTo(0.7,0.00001));
  });

  testWidgets('caneta, régua, seleção, borracha e histórico respeitam o gesto da caneta',(tester) async {
    tester.view.physicalSize = const Size(1500, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    List<InkStroke> strokes=[];
    await tester.pumpWidget(MaterialApp(home:DrawingPad(initial:const [],onChanged:(next)=>strokes=next)));
    final surface=find.byKey(const ValueKey('drawing-input'));
    final area=tester.getRect(surface);
    final a=area.topLeft+const Offset(40,40), b=a+const Offset(90,60);
    Future<void> tool(String name) async {
      await tester.tap(find.byTooltip(name));
      await tester.pumpAndSettle();
    }
    await tester.dragFrom(a,b-a);
    expect(strokes,isEmpty);
    await tester.sendEventToBinding(PointerDownEvent(pointer:21,kind:PointerDeviceKind.stylus,
      position:a,pressureMin:0,pressureMax:1,pressure:0.2,tilt:0.4,orientation:0.3));
    final palm=await tester.startGesture(a+const Offset(30,70),pointer:22);
    await palm.moveBy(const Offset(0,40));
    await palm.up();
    await tester.sendEventToBinding(PointerMoveEvent(pointer:21,kind:PointerDeviceKind.stylus,
      position:b,delta:b-a,pressureMin:0,pressureMax:1,pressure:0.9,tilt:0.6,orientation:0.3));
    await tester.sendEventToBinding(PointerUpEvent(pointer:21,kind:PointerDeviceKind.stylus,position:b));
    await tester.pump();
    expect(strokes.single.points.first.pressure,0.2);
    expect(strokes.single.points.last.tilt,greaterThan(0.4));
    await tool('Régua (R)');
    final line=await tester.startGesture(a+const Offset(10,85),kind:PointerDeviceKind.mouse);
    await line.moveBy(const Offset(15,40));
    await line.moveBy(const Offset(60,-40));
    await line.up();
    await tester.pump();
    expect(strokes.last.tool,'ruler');
    expect(strokes.last.points.length,2);
    await tool('Selecionar e mover (S)');
    final click=await tester.startGesture(a,kind:PointerDeviceKind.mouse);
    await click.up();
    await tester.pump();
    final before=strokes.first.points.first.position;
    final move=await tester.startGesture(a,kind:PointerDeviceKind.mouse);
    await move.moveBy(const Offset(50,0)); await move.up();
    await tester.pump();
    expect(strokes.first.points.first.position.dx,greaterThan(before.dx));
    await tool('Apagar traços selecionados');expect(strokes.length,1);
    await tool('Desfazer traço (Ctrl+Z)');expect(strokes.length,2);
    await tool('Refazer traço (Ctrl+Y)');expect(strokes.length,1);
    await tool('Borracha de traço (E)');
    final rub=await tester.startGesture(a+const Offset(10,85),kind:PointerDeviceKind.mouse);
    await rub.up();await tester.pump();
    expect(strokes,isEmpty);
    await tool('Marca-texto (M)');
    await tester.tap(find.text('Desenhar com o dedo'));
    await tester.pump(const Duration(seconds:1));
    final finger=await tester.createGesture();
    await finger.down(b,timeStamp:const Duration(seconds:2));
    await finger.moveBy(const Offset(15,0),timeStamp:const Duration(seconds:2));
    await finger.up(timeStamp:const Duration(seconds:2));
    await tester.pump();
    expect(strokes.single.marker,isTrue);
  });

  late AppDatabase db;
  late String noteId;
  setUp(() async {
    db=AppDatabase(NativeDatabase.memory());
    final sub=await db.subjectDao.createSubject(name:'Arte',colorHex:'#123456',iconKey:'book');
    noteId=await db.noteDao.createNote(subjectId:sub.id);
  });
  tearDown(()=>db.close());

  testWidgets('desenha na nota, reabre do SQLite e preserva uma cópia independente',(tester) async {
    await tester.pumpWidget(ProviderScope(overrides:[databaseProvider.overrideWithValue(db)],
      child:MaterialApp(localizationsDelegates:[AppFlowyEditorLocalizations.delegate],
        home:Scaffold(body:NoteEditorPane(noteId:noteId)))));
    await tester.pump();await tester.pump();
    await tester.tap(find.byTooltip('Inserir desenho'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desenhar'));
    await tester.pumpAndSettle();
    final canvas=find.byKey(const ValueKey('drawing-input'));
    final p=tester.getCenter(canvas);
    final pen=await tester.startGesture(p,kind:PointerDeviceKind.stylus);
    await pen.moveBy(const Offset(65,25));await pen.up();
    await tester.tap(find.byTooltip('Voltar à nota'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds:1));
    final blocks=await db.noteDao.getBlocksForNote(noteId);
    final drawing=blocks.singleWhere((b)=>b.type==canvasDrawingBlockType);
    final saved=jsonDecode(drawing.contentJson)['ink'] as List;
    expect(saved.length,1);
    expect(InkStroke.read(saved.first as Map).points.length,greaterThan(1));
    expect((await db.noteDao.watchNoteById(noteId).first)!.hasDrawings,isTrue);
    final copy=await db.noteDao.duplicateNote(noteId);
    final copyCanvas=DocumentMapper.extractCanvasState(await db.noteDao.getBlocksForNote(copy));
    expect(copyCanvas.floatingDrawings.single.strokes.length,1);
    await db.noteDao.saveNoteBlocks(noteId:noteId,blocks:[],previewText:'');
    expect((await db.noteDao.watchNoteById(noteId).first)!.hasDrawings,isFalse);
    final copyBlock=(await db.noteDao.getBlocksForNote(copy)).singleWhere((b)=>b.type==canvasDrawingBlockType);
    expect(copyBlock.id,isNot(drawing.id));
    expect(jsonDecode(copyBlock.contentJson)['ink'],saved);
    await tester.pump(const Duration(seconds:1));
  });
}
