// pubspec.yaml dependencies:
//   http: ^1.2.0
//   shared_preferences: ^2.2.0
//   video_player: ^2.8.0
//
// android/app/src/main/AndroidManifest.xml:
//   <uses-permission android:name="android.permission.INTERNET"/>
//   وفي وسم <application> أضف: android:usesCleartextTraffic="true"

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

void main() => runApp(const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: LoginPage(),
    ));

String normalizeHost(String h) {
  h = h.trim();
  if (!h.startsWith('http')) h = 'http://$h';
  return h.endsWith('/') ? h.substring(0, h.length - 1) : h;
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final host = TextEditingController();
  final user = TextEditingController();
  final pass = TextEditingController();
  bool loading = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    host.text = p.getString('host') ?? '';
    user.text = p.getString('user') ?? '';
    pass.text = p.getString('pass') ?? '';
    setState(() {});
  }

  Future<void> _connect() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final h = normalizeHost(host.text);
      final url =
          '$h/player_api.php?username=${user.text.trim()}&password=${pass.text.trim()}';
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
      final data = jsonDecode(r.body);
      if (data['user_info'] == null || data['user_info']['auth'] != 1) {
        throw 'بيانات الدخول غير صحيحة';
      }
      final p = await SharedPreferences.getInstance();
      await p.setString('host', h);
      await p.setString('user', user.text.trim());
      await p.setString('pass', pass.text.trim());
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ChannelsPage(host: h, user: user.text.trim(), pass: pass.text.trim())),
      );
    } catch (e) {
      error = 'فشل الاتصال: $e';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('تشغيل السيرفر')),
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: ListView(children: [
            TextField(
                controller: host,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                    labelText: 'الهوست (مثال: http://example.com:8080)')),
            TextField(
                controller: user,
                decoration: const InputDecoration(labelText: 'اسم المستخدم')),
            TextField(
                controller: pass,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'كلمة المرور')),
            const SizedBox(height: 20),
            FilledButton(
                onPressed: loading ? null : _connect,
                child: Text(loading ? 'جاري الاتصال...' : 'اتصال')),
            if (error != null)
              Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(error!, style: const TextStyle(color: Colors.red))),
          ]),
        ),
      ),
    );
  }
}

class ChannelsPage extends StatefulWidget {
  final String host, user, pass;
  const ChannelsPage({super.key, required this.host, required this.user, required this.pass});
  @override
  State<ChannelsPage> createState() => _ChannelsPageState();
}

class _ChannelsPageState extends State<ChannelsPage> {
  List channels = [];
  String query = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    final url =
        '${widget.host}/player_api.php?username=${widget.user}&password=${widget.pass}&action=get_live_streams';
    try {
      final r = await http.get(Uri.parse(url));
      channels = jsonDecode(r.body);
    } catch (_) {}
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final list = channels
        .where((c) => (c['name'] ?? '').toString().toLowerCase().contains(query.toLowerCase()))
        .toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: TextField(
            decoration: const InputDecoration(hintText: 'بحث عن قناة...', border: InputBorder.none),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final c = list[i];
                  return ListTile(
                    leading: (c['stream_icon'] ?? '').toString().isNotEmpty
                        ? Image.network(c['stream_icon'],
                            width: 40, errorBuilder: (_, __, ___) => const Icon(Icons.tv))
                        : const Icon(Icons.tv),
                    title: Text(c['name'] ?? ''),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PlayerPage(
                          title: c['name'] ?? '',
                          url:
                              '${widget.host}/live/${widget.user}/${widget.pass}/${c['stream_id']}.m3u8',
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class PlayerPage extends StatefulWidget {
  final String title, url;
  const PlayerPage({super.key, required this.title, required this.url});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late VideoPlayerController ctrl;

  @override
  void initState() {
    super.initState();
    ctrl = VideoPlayerController.networkUrl(Uri.parse(widget.url))
      ..initialize().then((_) {
        setState(() {});
        ctrl.play();
      });
  }

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      backgroundColor: Colors.black,
      body: Center(
        child: ctrl.value.isInitialized
            ? AspectRatio(aspectRatio: ctrl.value.aspectRatio, child: VideoPlayer(ctrl))
            : const CircularProgressIndicator(),
      ),
    );
  }
}
