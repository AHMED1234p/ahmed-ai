import 'dart:io';

import 'package:llm_llamacpp/llm_llamacpp.dart';
import 'package:path_provider/path_provider.dart';

/// Downloads and runs the Qwen3 GGUF model in the app's private storage.
class LocalModelService {
  static const modelRepoId = 'ggml-org/Qwen3-1.7B-GGUF';
  static const modelFileName = 'Qwen3-1.7B-Q4_K_M.gguf';
  static const minimumModelBytes = 1000000000;

  final LlamaCppRepository _modelManager = LlamaCppRepository();
  LlamaCppChatRepository? _chat;
  String? _modelPath;

  bool get isModelLoaded => _chat != null && _modelPath != null;

  Future<String> _expectedModelPath() async {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}/models/$modelFileName';
  }

  /// Returns the existing complete model path, or null if it is not installed.
  Future<String?> findDownloadedModel() async {
    final path = await _expectedModelPath();
    final file = File(path);
    if (!await file.exists()) return null;
    final size = await file.length();
    if (size < minimumModelBytes) {
      // A partial file must not be treated as an installed model.
      await file.delete();
      return null;
    }
    _modelPath = path;
    return path;
  }

  Future<String> downloadModel() async {
    final dir = await getApplicationSupportDirectory();
    final modelDir = Directory('${dir.path}/models');
    await modelDir.create(recursive: true);

    // Use the repository's exact published filename. This avoids ambiguous
    // or failed automatic quantization matching in the model resolver.
    final path = await _modelManager.getModel(
      modelRepoId,
      outputDir: modelDir.path,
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

    _modelPath = path;
    return path;
  }

  Future<void> loadModel() async {
    final path = _modelPath ?? await findDownloadedModel();
    if (path == null) throw StateError('لم يتم العثور على ملف النموذج. نزّله أولاً.');

    final chat = LlamaCppChatRepository(
      contextSize: 2048,
      batchSize: 256,
      threads: null,
      nGpuLayers: 0,
    );
    await chat.loadModel(path);
    _chat = chat;
    _modelPath = path;
  }

  Stream<String> generate(List<LLMMessage> history) async* {
    final chat = _chat;
    if (chat == null) throw StateError('النموذج غير محمّل.');
    final stream = chat.streamChat(
      'ahmed-qwen3',
      messages: [
        LLMMessage(
          role: LLMRole.system,
          content: 'أنت AHMED AI، مساعد ذكي ومفيد. أجب بالعربية الواضحة ما لم يطلب المستخدم لغة أخرى. كن دقيقاً ولا تدّعِ معرفة ما لا تعرفه.',
        ),
        ...history,
      ],
    );
    await for (final chunk in stream) {
      final token = chunk.message?.content ?? '';
      if (token.isNotEmpty) yield token;
    }
  }

  Future<void> dispose() async {
    _chat?.dispose();
    _chat = null;
    _modelManager.dispose();
  }
}
