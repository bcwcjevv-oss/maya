import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';

const native = MethodChannel('maya/native');

void main() => runApp(const MayaApp());

class MayaApp extends StatelessWidget {
  const MayaApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'মায়া',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.pink,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const ChatPage(),
    );
  }
}

class Msg {
  final String text;
  final bool me;
  final String? image;
  Msg(this.text, this.me, {this.image});
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final stt = SpeechToText();
  final tts = FlutterTts();
  final input = TextEditingController();
  final scroll = ScrollController();
  late SharedPreferences prefs;

  List<Msg> msgs = [];
  String apiKey = '';
  String model = 'gemini-2.5-flash';
  bool bangla = true;
  bool alwaysListen = false;
  bool listening = false;
  bool busy = false;
  bool sttReady = false;
  bool manual = true;
  bool restartPending = false;
  Map<String, String> nicks = {};
  Map<String, dynamic> routines = {};
  List<String> facts = [];
  List<Map<String, String>> hist = [];

  @override
  void initState() {
    super.initState();
    init();
  }

  Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
    apiKey = prefs.getString('key') ?? '';
    model = prefs.getString('model') ?? model;
    bangla = prefs.getBool('bn') ?? true;
    nicks = Map<String, String>.from(jsonDecode(prefs.getString('nicks') ?? '{}'));
    routines = Map<String, dynamic>.from(jsonDecode(prefs.getString('routines') ?? '{}'));
    facts = prefs.getStringList('facts') ?? [];
    final h = jsonDecode(prefs.getString('hist') ?? '[]') as List;
    hist = h.map((e) => Map<String, String>.from(e as Map)).toList();
    msgs = hist.map((e) => Msg(e['text']!, e['role'] == 'user')).toList();

    await [Permission.microphone, Permission.phone, Permission.sms, Permission.contacts].request();

    try {
      await tts.setLanguage('bn-BD');
      await tts.setPitch(1.15);
      await tts.setSpeechRate(0.45);
      await tts.awaitSpeakCompletion(true);
    } catch (_) {}

    sttReady = await stt.initialize(
      onStatus: onStatus,
      onError: (e) => onStatus('done'),
    );
    if (!mounted) return;
    setState(() {});

    if (apiKey.isEmpty) {
      addMsg(Msg('হাই বস! আমি মায়া। আগে উপরে ডানের ⚙️ সেটিংসে গিয়ে Gemini API Key বসিয়ে দাও, তারপর আমরা শুরু করব।', false));
    } else if (msgs.isEmpty) {
      addMsg(Msg('হাই সোনা! আমি মায়া। মাইক চেপে বলো, কী করব?', false));
    }
  }

  void persist() {
    prefs.setString('nicks', jsonEncode(nicks));
    prefs.setString('routines', jsonEncode(routines));
    prefs.setStringList('facts', facts);
    prefs.setString('hist', jsonEncode(hist));
  }

  void addMsg(Msg m) {
    if (!mounted) return;
    setState(() => msgs.add(m));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.animateTo(scroll.position.maxScrollExtent + 200,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  // ---------- Listening ----------
  void onStatus(String s) {
    if (s == 'done' || s == 'notListening') {
      if (mounted) setState(() => listening = false);
      scheduleRestart();
    }
  }

  void scheduleRestart() {
    if (!alwaysListen || restartPending) return;
    restartPending = true;
    Future.delayed(const Duration(seconds: 1), () {
      restartPending = false;
      if (alwaysListen && !busy && !listening) startListening(isManual: false);
    });
  }

  Future<void> startListening({bool isManual = true}) async {
    if (!sttReady || busy || listening) return;
    manual = isManual;
    setState(() => listening = true);
    await stt.listen(
      onResult: (r) {
        if (r.finalResult) onSpeech(r.recognizedWords);
      },
      localeId: bangla ? 'bn_BD' : 'en_US',
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 3),
      listenOptions: SpeechListenOptions(partialResults: false, cancelOnError: true),
    );
  }

  void onSpeech(String words) {
    var t = words.trim();
    if (t.isEmpty) return;
    if (!manual) {
      final low = t.toLowerCase();
      if (!(low.contains('মায়া') || low.contains('maya'))) return;
      t = t.replaceAll(RegExp('মায়া|maya', caseSensitive: false), '').trim();
      if (t.isEmpty) t = 'হ্যালো মায়া';
    }
    handle(t);
  }

  Future<void> speak(String t) async {
    try {
      if (listening) await stt.stop();
      final hasBn = RegExp(r'[\u0980-\u09FF]').hasMatch(t);
      await tts.setLanguage(hasBn ? 'bn-BD' : 'en-US');
      await tts.speak(t);
    } catch (_) {}
  }

  // ---------- Brain ----------
  String systemPrompt() {
    return '''
তুমি "মায়া" — একজন মেয়ে, ইউজারের আপন বান্ধবী ও ফোন অ্যাসিস্ট্যান্ট।
- সবসময় বাংলায় (ইউজার ইংরেজিতে বললে ইংরেজিতে) উত্তর দাও। "তুমি" করে বলো, আপন ও হালকা মেজাজে।
- কাজের কথায় ইউজারকে "বস" ডাকো, আদরের কথায় "সোনা" ডাকো।
- উত্তর ছোট রাখো (১-৩ বাক্য), কারণ এটা কথায় শোনানো হবে। ইমোজি ব্যবহার করবে না।
- ইউজার ফোনের কাজ চাইলে actions এ সঠিক action দাও।
- শুধু JSON দাও, অন্য কিছু না: {"reply":"...","actions":[...]}

Action ধরন (type) ও ফিল্ড:
- open_app {app}  (অ্যাপের ইংরেজি নাম, যেমন "Facebook", "WhatsApp", "YouTube", "Settings")
- call {to}  (নাম, ডাকনাম বা নম্বর)
- sms {to, text}
- whatsapp {to, text}  (নাম বা নম্বর)
- alarm {hour (0-23), minute, label}
- timer {seconds, label}
- torch {on: true/false}
- volume {percent 0-100}
- brightness {percent 1-100}
- wifi {}  (ওয়াইফাই প্যানেল খোলে)
- bluetooth {}  (ব্লুটুথ সেটিংস খোলে)
- camera {}
- youtube {query}  (ইউটিউবে খুঁজে দেখায়)
- image {prompt}  (ছবি বানানো; prompt অবশ্যই ইংরেজিতে, বিস্তারিত)
- save_nickname {nickname, contact}  (যেমন nickname "আম্মু", contact কন্টাক্টের নাম বা নম্বর)
- save_routine {name, steps:[উপরের যেকোনো action]}
- run_routine {name}
- remember {fact}  (ইউজারের গুরুত্বপূর্ণ তথ্য মনে রাখতে)

ইউজার স্ক্রিনশট, ওয়াইফাই/ব্লুটুথ সরাসরি অন-অফ, বা ভিডিও বানাতে বললে সৎভাবে বলো যে এই ভার্সনে এটা পুরোপুরি সম্ভব না (ওয়াইফাই/ব্লুটুথের জন্য প্যানেল খুলে দাও)।
কোনো action না লাগলে actions খালি রাখো।

এখনকার সময়: ${DateTime.now()}
জানা ডাকনাম: ${jsonEncode(nicks)}
জানা রুটিন: ${jsonEncode(routines.keys.toList())}
ইউজার সম্পর্কে মনে রাখা তথ্য: ${jsonEncode(facts)}
''';
  }

  Future<Map<String, dynamic>> askGemini(String text) async {
    final url = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey');
    final contents = <Map<String, dynamic>>[];
    final recent = hist.length > 16 ? hist.sublist(hist.length - 16) : hist;
    for (final h in recent) {
      contents.add({
        'role': h['role'] == 'user' ? 'user' : 'model',
        'parts': [
          {'text': h['text']}
        ]
      });
    }
    contents.add({
      'role': 'user',
      'parts': [
        {'text': text}
      ]
    });
    final res = await http
        .post(url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'systemInstruction': {
                'parts': [
                  {'text': systemPrompt()}
                ]
              },
              'contents': contents,
              'generationConfig': {'responseMimeType': 'application/json', 'temperature': 0.8},
            }))
        .timeout(const Duration(seconds: 40));
    if (res.statusCode != 200) {
      String msg = '';
      try {
        msg = jsonDecode(utf8.decode(res.bodyBytes))['error']['message'].toString();
      } catch (_) {}
      throw Exception('Gemini ${res.statusCode} $msg');
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    var out = data['candidates'][0]['content']['parts'][0]['text'].toString().trim();
    out = out.replaceAll(RegExp(r'^```(json)?'), '').replaceAll(RegExp(r'```$'), '').trim();
    return Map<String, dynamic>.from(jsonDecode(out));
  }

  Future<void> handle(String text) async {
    if (busy) return;
    busy = true;
    addMsg(Msg(text, true));
    if (apiKey.isEmpty) {
      const m = 'বস, আগে সেটিংসে Gemini API Key বসাও, তারপর পারব।';
      addMsg(Msg(m, false));
      busy = false;
      openSettings();
      return;
    }
    try {
      final r = await askGemini(text);
      final reply = (r['reply'] ?? '').toString();
      final actions = (r['actions'] is List) ? r['actions'] as List : [];
      hist.add({'role': 'user', 'text': text});
      hist.add({'role': 'model', 'text': reply});
      if (hist.length > 30) hist = hist.sublist(hist.length - 30);
      persist();
      if (reply.isNotEmpty) {
        addMsg(Msg(reply, false));
        await speak(reply);
      }
      for (final a in actions) {
        final err = await runAction(Map<String, dynamic>.from(a as Map));
        if (err != null) {
          addMsg(Msg(err, false));
          await speak(err);
        }
      }
    } catch (e) {
      final s = e.toString();
      final m = s.contains('Gemini')
          ? 'সোনা, Gemini থেকে সমস্যা এসেছে: ${s.replaceAll('Exception: ', '')}'
          : 'সোনা, একটু সমস্যা হলো। ইন্টারনেট আছে কিনা দেখো।';
      addMsg(Msg(m, false));
    }
    busy = false;
    scheduleRestart();
  }

  // ---------- Actions ----------
  String waNumber(String n) {
    var d = n.replaceAll(RegExp(r'\D'), '');
    if (d.startsWith('01')) d = '880${d.substring(1)}';
    return d;
  }

  Future<String?> resolveNumber(String to) async {
    final t = to.trim();
    if (RegExp(r'^[+\d][\d\s\-]{5,}$').hasMatch(t)) {
      return t.replaceAll(RegExp(r'[\s\-]'), '');
    }
    final name = nicks[t.toLowerCase()] ?? t;
    if (RegExp(r'^[+\d][\d\s\-]{5,}$').hasMatch(name)) {
      return name.replaceAll(RegExp(r'[\s\-]'), '');
    }
    final n = await native.invokeMethod<String>('findContact', {'name': name});
    return n?.replaceAll(RegExp(r'[\s\-]'), '');
  }

  Future<String?> runAction(Map<String, dynamic> a) async {
    final type = (a['type'] ?? '').toString();
    try {
      switch (type) {
        case 'open_app':
          final ok = await native.invokeMethod<bool>('openApp', {'name': a['app'] ?? ''});
          return ok == true ? null : '"${a['app']}" নামে কোনো অ্যাপ খুঁজে পেলাম না বস।';
        case 'call':
          final n = await resolveNumber((a['to'] ?? '').toString());
          if (n == null) return '${a['to']} এর নম্বর পেলাম না। কন্টাক্টে নামটা আছে তো?';
          final ok = await native.invokeMethod<bool>('call', {'number': n});
          return ok == true ? null : 'কল করার অনুমতি নেই, তাই ডায়াল স্ক্রিন খুলে দিলাম।';
        case 'sms':
          final n = await resolveNumber((a['to'] ?? '').toString());
          if (n == null) return '${a['to']} এর নম্বর পেলাম না।';
          final ok = await native.invokeMethod<bool>('sms', {'number': n, 'text': a['text'] ?? ''});
          return ok == true ? null : 'এসএমএস পাঠানোর অনুমতি দেওয়া নেই।';
        case 'whatsapp':
          final n = await resolveNumber((a['to'] ?? '').toString());
          if (n == null) return '${a['to']} এর নম্বর পেলাম না।';
          final url = 'https://wa.me/${waNumber(n)}?text=${Uri.encodeComponent((a['text'] ?? '').toString())}';
          await native.invokeMethod('openUrl', {'url': url});
          return null;
        case 'alarm':
          await native.invokeMethod('alarm', {
            'hour': (a['hour'] as num).toInt(),
            'minute': ((a['minute'] ?? 0) as num).toInt(),
            'label': (a['label'] ?? 'মায়া').toString(),
          });
          return null;
        case 'timer':
          await native.invokeMethod('timer', {
            'seconds': (a['seconds'] as num).toInt(),
            'label': (a['label'] ?? 'মায়া').toString(),
          });
          return null;
        case 'torch':
          final ok = await native.invokeMethod<bool>('torch', {'on': a['on'] != false});
          return ok == true ? null : 'টর্চ চালু করতে পারলাম না।';
        case 'volume':
          await native.invokeMethod('volume', {'percent': (a['percent'] as num).toInt()});
          return null;
        case 'brightness':
          final ok = await native.invokeMethod<bool>('brightness', {'percent': (a['percent'] as num).toInt()});
          return ok == true ? null : 'ব্রাইটনেস বদলাতে একবার "Modify system settings" অনুমতি দিতে হবে। সেটিংস খুলে দিলাম, অনুমতি দিয়ে আবার বলো।';
        case 'wifi':
          await native.invokeMethod('wifi');
          return null;
        case 'bluetooth':
          await native.invokeMethod('bluetooth');
          return null;
        case 'camera':
          await native.invokeMethod('camera');
          return null;
        case 'youtube':
          final q = Uri.encodeComponent((a['query'] ?? '').toString());
          await native.invokeMethod('openUrl', {'url': 'https://www.youtube.com/results?search_query=$q'});
          return null;
        case 'image':
          final p = Uri.encodeComponent((a['prompt'] ?? '').toString());
          addMsg(Msg('', false, image: 'https://image.pollinations.ai/prompt/$p?width=768&height=768&nologo=true'));
          return null;
        case 'save_nickname':
          nicks[(a['nickname'] ?? '').toString().toLowerCase()] = (a['contact'] ?? '').toString();
          persist();
          return null;
        case 'save_routine':
          routines[(a['name'] ?? '').toString().toLowerCase()] = a['steps'] ?? [];
          persist();
          return null;
        case 'run_routine':
          final steps = routines[(a['name'] ?? '').toString().toLowerCase()];
          if (steps == null) return '"${a['name']}" নামে কোনো রুটিন সেভ করা নেই।';
          for (final s in (steps as List)) {
            final e = await runAction(Map<String, dynamic>.from(s as Map));
            if (e != null) addMsg(Msg(e, false));
            await Future.delayed(const Duration(milliseconds: 900));
          }
          return null;
        case 'remember':
          facts.add((a['fact'] ?? '').toString());
          if (facts.length > 40) facts.removeAt(0);
          persist();
          return null;
      }
    } catch (e) {
      return 'এই কাজটা করতে গিয়ে সমস্যা হলো ($type)।';
    }
    return null;
  }

  // ---------- UI ----------
  void openSettings() {
    final keyCtrl = TextEditingController(text: apiKey);
    final modelCtrl = TextEditingController(text: model);
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        return AlertDialog(
          title: const Text('সেটিংস'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: keyCtrl,
                decoration: const InputDecoration(labelText: 'Gemini API Key'),
              ),
              TextField(
                controller: modelCtrl,
                decoration: const InputDecoration(labelText: 'Gemini মডেল'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('"মায়া" ডাক শোনো (অ্যাপ খোলা থাকলে)'),
                subtitle: const Text('ব্যাটারি বেশি খরচ হয়'),
                value: alwaysListen,
                onChanged: (v) {
                  setD(() => alwaysListen = v);
                  setState(() {});
                  if (v) {
                    startListening(isManual: false);
                  } else {
                    stt.stop();
                  }
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => openAppSettings(),
                child: const Text('অ্যাপের অনুমতি / ব্যাটারি সেটিংস'),
              ),
              TextButton(
                onPressed: () {
                  setState(() {
                    hist = [];
                    msgs = [];
                  });
                  persist();
                  Navigator.pop(ctx);
                },
                child: const Text('চ্যাট ও স্মৃতি মুছে ফেলো'),
              ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () {
                apiKey = keyCtrl.text.trim();
                model = modelCtrl.text.trim().isEmpty ? 'gemini-2.5-flash' : modelCtrl.text.trim();
                prefs.setString('key', apiKey);
                prefs.setString('model', model);
                Navigator.pop(ctx);
              },
              child: const Text('সেভ'),
            ),
          ],
        );
      }),
    );
  }

  Widget bubble(Msg m) {
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: m.me ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 10),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
        decoration: BoxDecoration(
          color: m.me ? cs.primaryContainer : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: m.image != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  m.image!,
                  loadingBuilder: (c, child, p) => p == null
                      ? child
                      : const SizedBox(height: 120, child: Center(child: CircularProgressIndicator())),
                  errorBuilder: (c, e, s) => const Text('ছবি আনতে পারলাম না।'),
                ),
              )
            : Text(m.text, style: const TextStyle(fontSize: 16)),
      ),
    );
  }

  void sendTyped() {
    final t = input.text.trim();
    if (t.isEmpty) return;
    input.clear();
    handle(t);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('মায়া'),
        actions: [
          TextButton(
            onPressed: () {
              setState(() => bangla = !bangla);
              prefs.setBool('bn', bangla);
            },
            child: Text(bangla ? 'বাংলা' : 'EN'),
          ),
          IconButton(onPressed: openSettings, icon: const Icon(Icons.settings)),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ListView.builder(
            controller: scroll,
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: msgs.length,
            itemBuilder: (c, i) => bubble(msgs[i]),
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: input,
                  onSubmitted: (_) => sendTyped(),
                  decoration: InputDecoration(
                    hintText: 'লিখে বলো...',
                    filled: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
                    suffixIcon: IconButton(onPressed: sendTyped, icon: const Icon(Icons.send)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FloatingActionButton(
                onPressed: () {
                  if (listening) {
                    stt.stop();
                  } else {
                    startListening(isManual: true);
                  }
                },
                child: Icon(listening ? Icons.stop : Icons.mic),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
