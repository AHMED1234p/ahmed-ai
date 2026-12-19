import 'package:llm_llamacpp/llm_llamacpp.dart';
import 'package:path_provider/path_provider.dart';

/// Local Qwen3 runtime. Model files are stored in the app's private directory.
class LocalModelService {
  static const modelRepoId = 'ggml-org/Qwen3-1.7B-GGUF';

  final LlamaCppRepository _modelManager = LlamaCppRepository();
  LlamaCppChatRepository? _chat;
  String? _modelPath;

  bool get isModelLoaded => _chat != null && _modelPath != null;

  Future<String> downloadModel() async {
    final dir = await getApplicationSupportDirectory();
    final modelDir = '${dir.path}/models';
    final path = await _modelManager.getModel(
      modelRepoId,
      outputDir: modelDir,
      quantization: QuantizationType.q4_k_m,
    );
    _modelPath = path;
    return path;
  }

  Future<void> loadModel() async {
    final path = _modelPath;
    if (path == null) throw StateError('نزّل النموذج أولاً.');
    final chat = LlamaCppChatRepository(
      contextSize: 2048,
      batchSize: 256,
      threads: null,
      nGpuLayers: 0, // CPU baseline; benchmark GPU/Vulkan separately.
    );
    await chat.loadModel(path);
    _chat = chat;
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
