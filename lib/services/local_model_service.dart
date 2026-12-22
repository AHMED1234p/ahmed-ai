import 'dart:io';

import 'package:llm_llamacpp/llm_llamacpp.dart';
import 'package:path_provider/path_provider.dart';

/// Manages GGUF models in the app-private models directory.
class LocalModelService {
  static const modelRepoId = 'ggml-org/Qwen3-1.7B-GGUF';
  static const modelFileName = 'Qwen3-1.7B-Q4_K_M.gguf';
  static const minimumModelBytes = 1000000000;

  final LlamaCppRepository _modelManager = LlamaCppRepository();
  LlamaCppChatRepository? _chat;
  String? _modelPath;

  bool get isModelLoaded => _chat != null && _modelPath != null;
  String? get activeModelPath => _modelPath;

  Future<Directory> _modelsDirectory() async {
    final appDir = await getApplicationSupportDirectory();
    final dir = Directory('${appDir.path}/models');
    await dir.create(recursive: true);
    return dir;
  }

  Future<File> _activeModelFile() async {
    final appDir = await getApplicationSupportDirectory();
    return File('${appDir.path}/active_model.txt');
  }

  Future<String?> findSavedModel() async {
    final marker = await _activeModelFile();
    if (!await marker.exists()) return null;
    final path = (await marker.readAsString()).trim();
    if (path.isEmpty || !await File(path).exists()) return null;
    return path;
  }

  Future<String> _expectedModelPath() async {
    final dir = await _modelsDirectory();
    return '${dir.path}/$modelFileName';
  }

  /// Lists valid GGUF files stored privately by this app.
  Future<List<File>> listModels() async {
    final dir = await _modelsDirectory();
    final files = <File>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && entity.path.toLowerCase().endsWith('.gguf')) {
        files.add(entity);
      }
    }
    files.sort((a, b) => a.uri.pathSegments.last.toLowerCase()
        .compareTo(b.uri.pathSegments.last.toLowerCase()));
    return files;
  }

  /// Copies a selected GGUF file into the app-private models directory.
  Future<File> importModel(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw StateError('لم يتم العثور على الملف المحدد.');
    }
    if (!source.path.toLowerCase().endsWith('.gguf')) {
      throw StateError('الملف المحدد ليس بصيغة GGUF.');
    }
    final size = await source.length();
    if (size < 100000000) {
      throw StateError('حجم الملف صغير بشكل غير متوقع؛ لم تتم إضافته.');
    }

    final dir = await _modelsDirectory();
    final originalName = source.uri.pathSegments.isNotEmpty
        ? Uri.decodeComponent(source.uri.pathSegments.last)
        : 'imported-model.gguf';
    final dot = originalName.lastIndexOf('.');
    final base = dot > 0 ? originalName.substring(0, dot) : originalName;
    final extension = dot > 0 ? originalName.substring(dot) : '.gguf';

    var destination = File('${dir.path}/$originalName');
    var suffix = 1;
    while (await destination.exists()) {
      destination = File('${dir.path}/${base}_$suffix$extension');
      suffix++;
    }

    if (source.absolute.path == destination.absolute.path) {
      return source;
    }
    return source.copy(destination.path);
  }

  Future<void> deleteModel(String path) async {
    if (_modelPath == path) {
      await unloadModel();
    }
    final marker = await _activeModelFile();
    if (await marker.exists() && (await marker.readAsString()).trim() == path) {
      await marker.delete();
    }
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  /// Returns the original Qwen model if it is installed.
  Future<String?> findDownloadedModel() async {
    final path = await _expectedModelPath();
    final file = File(path);
    if (!await file.exists()) return null;
    final size = await file.length();
    if (size < minimumModelBytes) {
      await file.delete();
      return null;
    }
    return path;
  }

  Future<String> downloadModel() async {
    final dir = await _modelsDirectory();
    final path = await _modelManager.getModel(
      modelRepoId,
      outputDir: dir.path,
      preferredFile: modelFileName,
    );

    final file = File(path);
    if (!await file.exists()) {
      throw StateError('اكتمل طلب التنزيل لكن ملف النموذج غير موجود: $path');
    }
    final size = await file.length();
    if (size < minimumModelBytes) {
      throw StateError(
        'ملف النموذج غير مكتمل (الحجم الحالي: $size بايت). '
        'احذف الملف الجزئي وأعد التنزيل.',
      );
    }
    return path;
  }

  Future<void> loadModel([String? requestedPath]) async {
    final path = requestedPath ?? await findDownloadedModel();
    if (path == null) {
      throw StateError('لم يتم العثور على نموذج. استورد ملف GGUF أو نزّل Qwen أولاً.');
    }
    final file = File(path);
    if (!await file.exists()) throw StateError('ملف النموذج غير موجود.');

    await unloadModel();
    final chat = LlamaCppChatRepository(
      contextSize: 2048,
      batchSize: 256,
      // Use every logical processor Android reports to Dart.
      // This maximizes CPU throughput, but can increase heat and contention.
      threads: Platform.numberOfProcessors,
      nGpuLayers: 0,
    );
    try {
      await chat.loadModel(
        path,
        options: const ModelLoadOptions(useMemoryMap: true),
      );
      _chat = chat;
      _modelPath = path;
      final marker = await _activeModelFile();
      await marker.writeAsString(path, flush: true);
    } catch (_) {
      chat.dispose();
      rethrow;
    }
  }

  Future<void> unloadModel() async {
    _chat?.dispose();
    _chat = null;
    _modelPath = null;
  }

  Stream<LLMChunk> generate(
    List<LLMMessage> history, {
    required int maxOutputTokens,
    required bool analysisMode,
  }) async* {
    final chat = _chat;
    if (chat == null) throw StateError('النموذج غير محمّل.');

    final systemPrompt = StringBuffer(
      'أنت AHMED AI، مساعد متخصص في البرمجة والأمن السيبراني. '
      'ساعد في تطوير البرمجيات، مراجعة الأكواد، تحليل الثغرات، أمن الشبكات والأنظمة، '
      'والاختبارات الأمنية المصرح بها. ارفض المساعدة في استهداف أنظمة أو أشخاص دون إذن. '
      'أجب بالعربية الواضحة ما لم يطلب المستخدم لغة أخرى، وكن دقيقاً ولا تخترع نتائج.',
    );
    if (analysisMode) {
      systemPrompt.write(
        ' حلّل المسألة بعناية قبل الإجابة، وافحص الافتراضات والحالات الحدّية، '
        'ثم اعرض خلاصة منهجك والنتيجة والخطوات العملية دون إطالة أو ادعاء عرض تفكير داخلي حرفي.',
      );
    }

    final stream = chat.streamChat(
      'ahmed-local-model',
      messages: [
        LLMMessage(role: LLMRole.system, content: systemPrompt.toString()),
        ...history,
      ],
      options: LLMChatOptions(
        temperature: 0.2,
        topP: 0.9,
        topK: 40,
        maxOutputTokens: maxOutputTokens,
      ),
    );
    await for (final chunk in stream) {
      yield chunk;
    }
  }

  Future<void> dispose() async {
    await unloadModel();
    _modelManager.dispose();
  }
}
