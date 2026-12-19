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
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _modelService = LocalModelService();
  final List<ChatMessage> _messages = [];
  bool _busy = false;
  bool _ready = false;
  String _modelStatus = 'جارٍ التحقق من النموذج...';

  @override
  void initState() {
    super.initState();
    _restoreModel();
  }

  Future<void> _restoreModel() async {
    try {
      final path = await _modelService.findDownloadedModel();
      if (path == null) {
        if (mounted) setState(() => _modelStatus = 'النموذج غير مثبت');
        return;
      }
      if (mounted) setState(() => _modelStatus = 'تم العثور على النموذج. جارٍ تحميله...');
      await _modelService.loadModel();
      if (!mounted) return;
      setState(() {
        _ready = true;
        _modelStatus = 'النموذج جاهز — يعمل محلياً';
      });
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
      await _modelService.downloadModel();
      if (!mounted) return;
      setState(() => _modelStatus = 'تم التنزيل. جارٍ تحميل النموذج في الذاكرة...');
      await _modelService.loadModel();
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

    try {
      final history = _messages
          .where((m) => !identical(m, answer))
          .map((m) => LLMMessage(
                role: m.fromUser ? LLMRole.user : LLMRole.assistant,
                content: m.text,
              ))
          .toList();

      await for (final token in _modelService.generate(history)) {
        if (!mounted) return;
        setState(() => answer.text += token);
        _scrollToBottom();
      }
      if (answer.text.trim().isEmpty) {
        setState(() => answer.text = 'لم يُرجع النموذج نصاً. حاول مرة أخرى.');
      }
    } catch (e) {
      if (mounted) setState(() => answer.text = 'حدث خطأ أثناء التوليد: $e');
    } finally {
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
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1B1D25),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('إعدادات AHMED AI',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.memory, color: Color(0xFFB7A7FF)),
                title: const Text('Qwen3 1.7B — Q4_K_M'),
                subtitle: Text(_modelStatus),
              ),
              const Text(
                'يحتاج التنزيل الأول إلى اتصال بالإنترنت ومساحة تخزين كافية. بعد اكتماله، يتم توليد الإجابات محلياً.',
                style: TextStyle(color: Colors.white70, height: 1.5),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () {
                          Navigator.pop(sheetContext);
                          _setupModel();
                        },
                  icon: const Icon(Icons.download),
                  label: Text(_ready ? 'إعادة تحميل النموذج' : 'تنزيل وتجهيز النموذج'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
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
        child: Text(message.text, style: const TextStyle(height: 1.5)),
      ),
    );
  }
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
