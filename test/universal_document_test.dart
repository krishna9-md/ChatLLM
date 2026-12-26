import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/core/services/document_service.dart';

void main() {
  group('DocumentService Universal Ingestion Tests', () {
    test('detectFileType categorizes various extensions accurately', () {
      expect(DocumentService.detectFileType('main.cpp'), DocumentType.code);
      expect(DocumentService.detectFileType('header.h'), DocumentType.code);
      expect(DocumentService.detectFileType('engine.hpp'), DocumentType.code);
      expect(DocumentService.detectFileType('script.py'), DocumentType.code);
      expect(DocumentService.detectFileType('app.dart'), DocumentType.code);
      expect(DocumentService.detectFileType('index.ts'), DocumentType.code);
      expect(DocumentService.detectFileType('config.json'), DocumentType.code);
      expect(DocumentService.detectFileType('query.sql'), DocumentType.code);
      expect(DocumentService.detectFileType('Makefile'), DocumentType.code);
      expect(DocumentService.detectFileType('Dockerfile'), DocumentType.code);

      expect(DocumentService.detectFileType('document.pdf'), DocumentType.pdf);
      expect(DocumentService.detectFileType('README.md'), DocumentType.document);
      expect(DocumentService.detectFileType('notes.txt'), DocumentType.document);
      expect(DocumentService.detectFileType('data.csv'), DocumentType.document);

      expect(DocumentService.detectFileType('photo.png'), DocumentType.image);
      expect(DocumentService.detectFileType('diagram.svg'), DocumentType.image);
      expect(DocumentService.detectFileType('banner.webp'), DocumentType.image);

      expect(DocumentService.detectFileType('recording.mp4'), DocumentType.video);
      expect(DocumentService.detectFileType('movie.mkv'), DocumentType.video);
      expect(DocumentService.detectFileType('clip.webm'), DocumentType.video);

      expect(DocumentService.detectFileType('podcast.mp3'), DocumentType.audio);
      expect(DocumentService.detectFileType('voice.wav'), DocumentType.audio);
      expect(DocumentService.detectFileType('song.m4a'), DocumentType.audio);

      expect(DocumentService.detectFileType('archive.zip'), DocumentType.archive);
      expect(DocumentService.detectFileType('backup.tar.gz'), DocumentType.archive);
      expect(DocumentService.detectFileType('firmware.bin'), DocumentType.binary);
    });

    test('processFile reads source code files properly', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_test_');
      try {
        final codeFile = File('${tempDir.path}/test_source.cpp');
        await codeFile.writeAsString('#include <iostream>\nint main() { return 0; }');

        final staged = await DocumentService.processFile(codeFile);
        expect(staged.name, 'test_source.cpp');
        expect(staged.fileType, DocumentType.code);
        expect(staged.extractedText, contains('#include <iostream>'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('processFile formats video attachment safely without reading binary dump', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_test_');
      try {
        final videoFile = File('${tempDir.path}/sample.mp4');
        await videoFile.writeAsBytes([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70]);

        final staged = await DocumentService.processFile(videoFile);
        expect(staged.name, 'sample.mp4');
        expect(staged.fileType, DocumentType.video);
        expect(staged.extractedText, contains('[ATTACHED VIDEO: sample.mp4'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('processFile formats svg markup as readable text', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_test_');
      try {
        final svgFile = File('${tempDir.path}/icon.svg');
        await svgFile.writeAsString('<svg><circle cx="50" cy="50" r="40"/></svg>');

        final staged = await DocumentService.processFile(svgFile);
        expect(staged.name, 'icon.svg');
        expect(staged.fileType, DocumentType.image);
        expect(staged.extractedText, contains('<svg><circle'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
