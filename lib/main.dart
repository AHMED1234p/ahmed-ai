import 'dart:io';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:llm_llamacpp/llm_llamacpp.dart';
import 'services/local_model_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AhmedAiApp());
}

class AhmedAiApp extends StatelessWidget {
  const AhmedAiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AHMED AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF101116),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF9B87F5),
          brightness: Brightness.dark,
          surface: const Color(0xFF1B1D25),
        ),
        useMaterial3: true,
      ),
      home: const ChatScreen(),
    );
  }
}

class ChatMessage {
  ChatMessage({required this.text, required this.fromUser});
  String text;
  final bool fromUser;
  Duration? firstOutputLatency;
  Duration? generationDuration;
  int outputChunks = 0;
  int outputCharacters = 0;
  int? promptTokens;
  int? completionTokens;
  int? memoryBeforeBytes;
  int? memoryAfterLoadBytes;
  int? peakMemoryBytes;
  int? memoryAfterGenerationBytes;
  bool memoryPressureInterrupted = false;

  double? get charactersPerSecond {
    final micros = generationDuration?.inMicroseconds;
    if (micros == null || micros <= 0) return null;
    return outputCharacters * 1000000 / micros;
  }

  double? get tokensPerSecond {
    final micros = generationDuration?.inMicroseconds;
    if (completionTokens == null || micros == null || micros <= 0) return null;
    return completionTokens! * 1000000 / micros;
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _modelService = LocalModelService();
  final List<ChatMessage> _messages = [];
  bool _busy = false;
  bool _ready = false;
  String _modelStatus = 'جارٍ التحقق من النماذج...';
  List<File> _models = [];
  bool _memoryPressure = false;
  String _responseMode = 'متوازن';
  bool _thinkingMode = false;
  int get _maxOutputTokens {
    switch (_responseMode) {
      case 'سريع':
        return 256;
      case 'مفصل':
        return 1024;
      default:
        return 512;
    }
  }
  Timer? _memoryMonitor;
  int? _lastObservedRss;
  int? _lastMemoryBeforeLoadBytes;
  int? _lastMemoryAfterLoadBytes;

  int? _readProcessRss() {
    try { return ProcessInfo.currentRss; } catch (_) { return null; }
  }

  void _startMemoryMonitor(ChatMessage answer) {
    _memoryMonitor?.cancel();
    void sample() {
      final rss = _readProcessRss();
      if (rss == null) return;
      _lastObservedRss = rss;
      if (answer.peakMemoryBytes == null || rss > answer.peakMemoryBytes!) {
        answer.peakMemoryBytes = rss;
      }
    }
    sample();
    _memoryMonitor = Timer.periodic(const Duration(seconds: 2), (_) => sample());
  }

  void _stopMemoryMonitor(ChatMessage answer) {
    _memoryMonitor?.cancel();
    _memoryMonitor = null;
    answer.memoryAfterGenerationBytes = _readProcessRss();
  }

  @override
  void didHaveMemoryPressure() {
    _memoryPressure = true;
    if (mounted) setState(() => _modelStatus = 'تحذير: Android أبلغ عن ضغط على الذاكرة؛ يجري إيقاف التوليد بأمان.');
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshModels();
    _restoreModel();
  }

  Future<void> _refreshModels() async {
    try {
      final files = await _modelService.listModels();
      if (mounted) setState(() => _models = files);
    } catch (e) {
      if (mounted) setState(() => _modelStatus = 'تعذر قراءة مكتبة النماذج: $e');
    }
  }

  String _modelName(File file) => file.uri.pathSegments.last;

  String _modelSize(File file) {
    final bytes = file.lengthSync();
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<void> _importModel() async {
    if (_busy) return;
    try {
      // Android's document picker may reject custom extension filters.
      // Use the system picker without a filter, then validate the selected
      // file's .gguf extension in LocalModelService.importModel().
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        withData: false,
      );
      if (result == null || result.files.single.path == null) return;
      setState(() {
        _busy = true;
        _modelStatus = 'جارٍ نسخ النموذج إلى مساحة التطبيق الخاصة...';
      });
      final imported = await _modelService.importModel(result.files.single.path!);
      await _refreshModels();
      if (!mounted) return;
      setState(() => _modelStatus = 'تم استيراد ${_modelName(imported)}');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم استيراد النموذج: ${_modelName(imported)}')),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _modelStatus = 'تعذر استيراد النموذج: $e');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل استيراد النموذج: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selectModel(File file) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _modelStatus = 'جارٍ تحميل ${_modelName(file)}...';
    });
    final memoryBeforeLoad = _readProcessRss();
    _lastMemoryBeforeLoadBytes = memoryBeforeLoad;
    try {
      await _modelService.loadModel(file.path);
      if (!mounted) return;
      setState(() {
        _ready = true;
        _modelStatus = 'النموذج النشط: ${_modelName(file)}';
        _lastObservedRss = _readProcessRss();
        _lastMemoryAfterLoadBytes = _lastObservedRss;
      });
      await _refreshModels();
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() {
        _ready = false;
        _modelStatus = 'تعذر تحميل النموذج: $e';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteModel(File file) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف النموذج؟'),
        content: Text('سيتم حذف ${_modelName(file)} من مساحة التطبيق.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('حذف')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _modelService.deleteModel(file.path);
      await _refreshModels();
      if (_modelService.activeModelPath == null && mounted) {
        setState(() {
          _ready = false;
          _modelStatus = 'تم حذف النموذج النشط';
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر حذف النموذج: $e')),
        );
      }
    }
  }

  Future<void> _restoreModel() async {
    try {
      final path = await _modelService.findSavedModel() ??
          await _modelService.findDownloadedModel();
      if (path == null) {
        if (mounted) setState(() => _modelStatus = 'لا يوجد نموذج نشط. استورد ملف GGUF للبدء.');
        return;
      }
      if (mounted) setState(() => _modelStatus = 'تم العثور على نموذج محفوظ. جارٍ تحميله...');
      await _modelService.loadModel(path);
      if (!mounted) return;
      setState(() {
        _ready = true;
        _modelStatus = 'النموذج جاهز — يعمل محلياً';
      });
      await _refreshModels();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ready = false;
        _modelStatus = 'تعذر تحميل النموذج المحفوظ: $e';
      });
    }
  }

  Future<void> _setupModel() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _modelStatus = 'جارٍ تنزيل نموذج Qwen3...';
    });
    try {
      final path = await _modelService.downloadModel();
      if (!mounted) return;
      setState(() => _modelStatus = 'تم التنزيل. جارٍ تحميل النموذج في الذاكرة...');
      await _modelService.loadModel(path);
      await _refreshModels();
      if (!mounted) return;
      setState(() {
        _ready = true;
        _modelStatus = 'النموذج جاهز — يعمل محلياً';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم تجهيز AHMED AI للعمل دون إنترنت.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _modelStatus = 'تعذر تجهيز النموذج: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final prompt = _controller.text.trim();
    if (prompt.isEmpty || _busy) return;
    _controller.clear();

    final userMessage = ChatMessage(text: prompt, fromUser: true);
    final answer = ChatMessage(text: '', fromUser: false);
    setState(() {
      _messages.add(userMessage);
      _messages.add(answer);
      _busy = true;
    });
    _scrollToBottom();

    if (!_ready) {
      setState(() {
        answer.text = 'يرجى تثبيت النموذج أولاً من الإعدادات. بعد ذلك ستعمل المحادثة دون إنترنت.';
        _busy = false;
      });
      return;
    }

    answer.memoryBeforeBytes = _lastMemoryBeforeLoadBytes;
    answer.memoryAfterLoadBytes = _lastMemoryAfterLoadBytes;
    _memoryPressure = false;
    _startMemoryMonitor(answer);
    final generationClock = Stopwatch()..start();
    var firstOutputRecorded = false;
    try {
      final history = _messages
          .where((m) => !identical(m, answer))
          .map((m) => LLMMessage(
                role: m.fromUser ? LLMRole.user : LLMRole.assistant,
                content: m.text,
              ))
          .toList();

      await for (final chunk in _modelService.generate(
        history,
        maxOutputTokens: _maxOutputTokens,
        analysisMode: _thinkingMode,
      )) {
        if (!mounted) return;
        if (_memoryPressure) {
          answer.memoryPressureInterrupted = true;
          break;
        }
        final usage = chunk.usage;
        if (usage != null) {
          answer.promptTokens = usage.promptTokens;
          answer.completionTokens = usage.completionTokens;
        }
        answer.promptTokens ??= chunk.promptEvalCount;
        answer.completionTokens ??= chunk.evalCount;
        final content = chunk.message?.content ?? '';
        if (content.isNotEmpty) {
          if (!firstOutputRecorded) {
            answer.firstOutputLatency = generationClock.elapsed;
            firstOutputRecorded = true;
          }
          answer.outputChunks++;
          answer.outputCharacters += content.runes.length;
          setState(() => answer.text += content);
          _scrollToBottom();
        }
      }
      answer.generationDuration = generationClock.elapsed;
      if (answer.memoryPressureInterrupted) {
        await _modelService.unloadModel();
        if (mounted) setState(() { _ready = false; _modelStatus = 'أُوقف التوليد بسبب ضغط الذاكرة، وتم تحرير النموذج من الذاكرة.'; });
        answer.text += '\n\n[أُوقف التوليد لحماية الهاتف من ضغط الذاكرة.]';
      }
      if (answer.text.trim().isEmpty) {
        setState(() => answer.text = 'لم يُرجع النموذج نصاً. حاول مرة أخرى.');
      }
    } catch (e) {
      answer.generationDuration ??= generationClock.elapsed;
      if (mounted) setState(() => answer.text = 'حدث خطأ أثناء التوليد: $e');
    } finally {
      _stopMemoryMonitor(answer);
      if (mounted) setState(() => _busy = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _showSettings() async {
    await _refreshModels();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1B1D25),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(22, 22, 22, 22 + MediaQuery.of(sheetContext).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('إدارة النماذج المحلية',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text(
                  'تُحفظ الملفات المستوردة داخل مساحة AHMED AI الخاصة. اختر نموذجاً واحداً لتحميله في الذاكرة.',
                  style: TextStyle(color: Colors.white70, height: 1.5),
                ),
                const SizedBox(height: 14),
                if (_models.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Center(child: Text('لا توجد نماذج مستوردة بعد.')),
                  ),
                ..._models.map((file) {
                  final active = _modelService.activeModelPath == file.path;
                  return Card(
                    color: const Color(0xFF252733),
                    child: ListTile(
                      leading: Icon(
                        active ? Icons.check_circle : Icons.memory,
                        color: active ? Colors.greenAccent : const Color(0xFFB7A7FF),
                      ),
                      title: Text(_modelName(file), maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${_modelSize(file)} · GGUF${active ? ' · نشط' : ''}'),
                      onTap: _busy ? null : () => _selectModel(file),
                      trailing: IconButton(
                        tooltip: 'حذف النموذج',
                        onPressed: _busy ? null : () => _deleteModel(file),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () {
                      Navigator.pop(sheetContext);
                      _importModel();
                    },
                    icon: const Icon(Icons.add),
                    label: const Text('استيراد نموذج GGUF من الهاتف'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () {
                      Navigator.pop(sheetContext);
                      _setupModel();
                    },
                    icon: const Icon(Icons.download),
                    label: const Text('تنزيل نموذج Qwen من الإنترنت'),
                  ),
                ),
                const SizedBox(height: 8),
                const Divider(color: Colors.white12, height: 24),
                const Text('إعدادات التوليد',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _responseMode,
                  decoration: const InputDecoration(
                    labelText: 'سرعة / طول الرد',
                    helperText: 'سريع: 256 · متوازن: 512 · مفصل: 1024 رمز كحد أقصى',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'سريع', child: Text('سريع — ردود أقصر')),
                    DropdownMenuItem(value: 'متوازن', child: Text('متوازن — افتراضي')),
                    DropdownMenuItem(value: 'مفصل', child: Text('مفصل — ردود أطول')),
                  ],
                  onChanged: _busy ? null : (value) {
                    if (value != null) setState(() => _responseMode = value);
                  },
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('وضع التفكير / التحليل'),
                  subtitle: const Text('يطلب فحص الافتراضات والحالات الحدّية وتقديم خلاصة التحليل؛ لا يضيف قدرة استدلال أصلية للنموذج.'),
                  value: _thinkingMode,
                  onChanged: _busy ? null : (value) => setState(() => _thinkingMode = value),
                ),
                const SizedBox(height: 8),
                const Text(
                  'تحسين الذاكرة: memory mapping مفعّل، ودفعة المعالجة 128، وخيوط CPU محددة بـ 4. لا يوجد تفريغ إلى GPU حالياً لتجنب مسار Vulkan الذي سبب انهياراً سابقاً.',
                  style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.4),
                ),
                const SizedBox(height: 10),
                Text(_modelStatus, style: const TextStyle(color: Colors.white60, fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _memoryMonitor?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _scrollController.dispose();
    _modelService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF101116),
          title: const Row(children: [
            Icon(Icons.auto_awesome, color: Color(0xFFB7A7FF)),
            SizedBox(width: 9),
            Text('AHMED AI', style: TextStyle(fontWeight: FontWeight.bold)),
          ]),
          actions: [
            IconButton(
              tooltip: 'محادثة جديدة',
              onPressed: _busy ? null : () => setState(() => _messages.clear()),
              icon: const Icon(Icons.add_comment_outlined),
            ),
            IconButton(
              tooltip: 'الإعدادات',
              onPressed: _showSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
        body: Column(children: [
          if (!_ready)
            Material(
              color: const Color(0xFF282337),
              child: InkWell(
                onTap: _showSettings,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(children: [
                    const Icon(Icons.cloud_download_outlined, color: Color(0xFFB7A7FF)),
                    const SizedBox(width: 9),
                    Expanded(child: Text(_modelStatus, style: const TextStyle(fontSize: 12))),
                    const Text('إعداد', style: TextStyle(color: Color(0xFFB7A7FF))),
                  ]),
                ),
              ),
            ),
          Expanded(
            child: _messages.isEmpty
                ? _WelcomeView(onPrompt: (value) {
                    _controller.text = value;
                    _send();
                  })
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) =>
                        _MessageBubble(message: _messages[index]),
                  ),
          ),
          _Composer(controller: _controller, onSend: _send, busy: _busy),
          const Padding(
            padding: EdgeInsets.only(bottom: 9, top: 5),
            child: Text('تُعالج الرسائل على الجهاز بعد تثبيت النموذج',
                style: TextStyle(fontSize: 10, color: Colors.white38)),
          ),
        ]),
      ),
    );
  }
}

class _WelcomeView extends StatelessWidget {
  const _WelcomeView({required this.onPrompt});
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    const prompts = ['اشرح لي الذكاء الاصطناعي', 'ترجم هذه الجملة', 'ساعدني في كتابة برنامج'];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: const Color(0xFF272334),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Icon(Icons.auto_awesome, size: 34, color: Color(0xFFB7A7FF)),
          ),
          const SizedBox(height: 20),
          const Text('مرحباً بك في AHMED AI',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
          const SizedBox(height: 9),
          const Text('مساعدك الذكي، يعمل محلياً ويحافظ على خصوصية محادثاتك.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, height: 1.5)),
          const SizedBox(height: 26),
          ...prompts.map((prompt) => Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onPrompt(prompt),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1B1D25),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white10),
                    ),
                    child: Row(children: [
                      const Icon(Icons.arrow_back, size: 17, color: Color(0xFFB7A7FF)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(prompt)),
                    ]),
                  ),
                ),
              )),
        ]),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: message.fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 330),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
        decoration: BoxDecoration(
          color: message.fromUser ? const Color(0xFF343044) : const Color(0xFF1B1D25),
          borderRadius: BorderRadius.circular(17),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message.text, style: const TextStyle(height: 1.5)),
            if (!message.fromUser && message.generationDuration != null) ...[
              const SizedBox(height: 9),
              const Divider(height: 1, color: Colors.white12),
              const SizedBox(height: 7),
              Wrap(
                spacing: 12,
                runSpacing: 5,
                children: [
                  if (message.firstOutputLatency != null)
                    _MetricLabel(icon: Icons.bolt, label: 'أول استجابة', value: _formatDuration(message.firstOutputLatency!)),
                  _MetricLabel(icon: Icons.timer_outlined, label: 'زمن التوليد', value: _formatDuration(message.generationDuration!)),
                  _MetricLabel(icon: Icons.text_fields, label: 'الأحرف', value: message.outputCharacters.toString()),
                  _MetricLabel(icon: Icons.speed, label: 'حرف/ث', value: (message.charactersPerSecond ?? 0).toStringAsFixed(1)),
                  _MetricLabel(icon: Icons.view_stream_outlined, label: 'دفعات العرض', value: message.outputChunks.toString()),
                  _MetricLabel(icon: Icons.numbers, label: 'رموز الإدخال', value: message.promptTokens?.toString() ?? 'غير متاح'),
                  _MetricLabel(icon: Icons.token, label: 'رموز الإخراج', value: message.completionTokens?.toString() ?? 'غير متاح'),
                  if (message.tokensPerSecond != null)
                    _MetricLabel(icon: Icons.speed, label: 'رمز/ث', value: message.tokensPerSecond!.toStringAsFixed(2)),
                  if (message.memoryBeforeBytes != null) _MetricLabel(icon: Icons.memory, label: 'RAM قبل تحميل النموذج', value: _formatBytes(message.memoryBeforeBytes!)),
                  if (message.memoryAfterLoadBytes != null) _MetricLabel(icon: Icons.memory, label: 'RAM بعد التحميل', value: _formatBytes(message.memoryAfterLoadBytes!)),
                  if (message.peakMemoryBytes != null) _MetricLabel(icon: Icons.trending_up, label: 'أعلى RAM للتطبيق', value: _formatBytes(message.peakMemoryBytes!)),
                  if (message.memoryAfterGenerationBytes != null) _MetricLabel(icon: Icons.memory_outlined, label: 'RAM بعد التوليد', value: _formatBytes(message.memoryAfterGenerationBytes!)),
                ],
              ),
              const SizedBox(height: 4),
              const Text('RAM تقيس الذاكرة المقيمة لعملية التطبيق (RSS)، وليست إجمالي ذاكرة الهاتف. القياسات دورية وقد تفوّت القمم القصيرة.', style: TextStyle(fontSize: 9, color: Colors.white38)),
              const Text('عداد Tokens يعتمد على بيانات المحرك إن أرسلها؛ قد لا يوفر llama.cpp عدد رموز الإدخال/الإخراج في كل بناء، وعندها يظهر «غير متاح» بدلاً من تقدير مضلل.', style: TextStyle(fontSize: 9, color: Colors.white38)),
            ],
          ],
        ),
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
}

String _formatDuration(Duration duration) {
  if (duration.inMilliseconds < 1000) return duration.inMilliseconds.toString() + ' ms';
  return (duration.inMilliseconds / 1000).toStringAsFixed(2) + ' s';
}

class _MetricLabel extends StatelessWidget {
  const _MetricLabel({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 12, color: const Color(0xFFB7A7FF)),
      const SizedBox(width: 4),
      Text(label + ': ' + value, style: const TextStyle(fontSize: 10, color: Colors.white60)),
    ],
  );
}
class _Composer extends StatelessWidget {
  const _Composer({required this.controller, required this.onSend, required this.busy});
  final TextEditingController controller;
  final VoidCallback onSend;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1B1D25),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(children: [
          const SizedBox(width: 15),
          Expanded(
            child: TextField(
              controller: controller,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              decoration: const InputDecoration(
                hintText: 'اكتب رسالتك إلى AHMED AI...',
                border: InputBorder.none,
              ),
            ),
          ),
          IconButton.filled(
            onPressed: busy ? null : onSend,
            icon: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.arrow_upward),
          ),
          const SizedBox(width: 7),
        ]),
      ),
    );
  }
}
