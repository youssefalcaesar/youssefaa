import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

const gold = Color(0xFFD4AF37);
const bg = Color(0xFF0D0D12);
const cardColor = Color(0xFF17171F);

void main() => runApp(const QaisarApp());

class QaisarApp extends StatelessWidget {
  const QaisarApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'القيصر',
        theme: ThemeData.dark(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: bg,
          colorScheme: const ColorScheme.dark(primary: gold, surface: cardColor),
          appBarTheme: const AppBarTheme(
              backgroundColor: bg, foregroundColor: gold, centerTitle: true),
        ),
        builder: (c, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const SplashPage(),
      );
}

// ---------------------------------------------------------------- helpers

String s(dynamic v) => v == null ? '' : v.toString();

String normalizeHost(String h) {
  h = h.trim();
  if (!h.startsWith('http')) h = 'http://$h';
  while (h.endsWith('/')) {
    h = h.substring(0, h.length - 1);
  }
  return h;
}

String fmt(Duration d) {
  String t(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours;
  return '${h > 0 ? '$h:' : ''}${t(d.inMinutes % 60)}:${t(d.inSeconds % 60)}';
}

Widget poster(String url, {BoxFit fit = BoxFit.cover}) => url.isEmpty
    ? const Center(child: Icon(Icons.image, color: Colors.white38))
    : Image.network(url,
        fit: fit,
        errorBuilder: (_, __, ___) =>
            const Center(child: Icon(Icons.broken_image, color: Colors.white38)));

// ---------------------------------------------------------------- api

class Api {
  final String host, user, pass;
  Api(this.host, this.user, this.pass);

  String get base =>
      '$host/player_api.php?username=${Uri.encodeComponent(user)}&password=${Uri.encodeComponent(pass)}';

  Future<dynamic> get(String action, [String extra = '']) async {
    final r = await http
        .get(Uri.parse('$base&action=$action$extra'))
        .timeout(const Duration(seconds: 40));
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  String live(String id) => '$host/live/$user/$pass/$id.m3u8';
  String movie(String id, String ext) => '$host/movie/$user/$pass/$id.$ext';
  String episode(String id, String ext) => '$host/series/$user/$pass/$id.$ext';
}

class Item {
  final String type, id, name, icon, ext, cat;
  const Item(this.type, this.id, this.name, this.icon, this.ext, this.cat);
  Map<String, dynamic> toJson() =>
      {'t': type, 'i': id, 'n': name, 'ic': icon, 'e': ext, 'c': cat};
  factory Item.fromJson(Map<String, dynamic> j) =>
      Item(s(j['t']), s(j['i']), s(j['n']), s(j['ic']), s(j['e']), s(j['c']));
}

Item parseItem(String type, dynamic m) {
  if (type == 'series') {
    return Item(type, s(m['series_id']), s(m['name']), s(m['cover']), '',
        s(m['category_id']));
  }
  String ext = 'm3u8';
  if (type == 'movie') {
    ext = s(m['container_extension']).isEmpty ? 'mp4' : s(m['container_extension']);
  }
  return Item(type, s(m['stream_id']), s(m['name']), s(m['stream_icon']), ext,
      s(m['category_id']));
}

// ---------------------------------------------------------------- servers

class Server {
  final String id, name, host, user, pass;
  const Server(this.id, this.name, this.host, this.user, this.pass);
  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'host': host, 'user': user, 'pass': pass};
  factory Server.fromJson(Map<String, dynamic> j) =>
      Server(s(j['id']), s(j['name']), s(j['host']), s(j['user']), s(j['pass']));
}

Future<void> saveServers(List<Server> l) async {
  final p = await SharedPreferences.getInstance();
  await p.setString('servers', jsonEncode(l.map((e) => e.toJson()).toList()));
}

Future<List<Server>> loadServers() async {
  final p = await SharedPreferences.getInstance();
  final raw = p.getString('servers');
  if (raw != null) {
    try {
      return (jsonDecode(raw) as List)
          .map((e) => Server.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {}
  }
  // نقل بيانات السيرفر القديم (النسخة السابقة) إن وجدت
  final h = p.getString('host') ?? '';
  if (h.isNotEmpty) {
    final sv = Server('1', 'سيرفري', h, p.getString('user') ?? '', p.getString('pass') ?? '');
    await saveServers([sv]);
    return [sv];
  }
  return [];
}

Future<Api?> connectServer(BuildContext ctx, Server sv) async {
  final api = Api(normalizeHost(sv.host), sv.user.trim(), sv.pass.trim());
  try {
    final data = await api.get('').timeout(const Duration(seconds: 20));
    final info = data is Map ? data['user_info'] : null;
    if (info == null || s(info['auth']) != '1') {
      throw 'بيانات الدخول غير صحيحة';
    }
    return api;
  } catch (e) {
    if (ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(content: Text('فشل الاتصال بـ ${sv.name}: $e')));
    }
    return null;
  }
}

Widget dlgField(TextEditingController c, String label,
        {bool obscure = false, TextInputType? type}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        obscureText: obscure,
        keyboardType: type,
        decoration: InputDecoration(
          labelText: label,
          filled: true,
          fillColor: bg,
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        ),
      ),
    );

Future<Server?> serverDialog(BuildContext ctx, [Server? old]) {
  final n = TextEditingController(text: old?.name ?? '');
  final u = TextEditingController(text: old?.user ?? '');
  final p = TextEditingController(text: old?.pass ?? '');
  final h = TextEditingController(text: old?.host ?? '');
  return showDialog<Server>(
    context: ctx,
    builder: (dctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(old == null ? 'إضافة سيرفر' : 'تعديل السيرفر',
          style: const TextStyle(color: gold)),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          dlgField(n, 'اسم السيرفر (للتمييز)'),
          dlgField(u, 'اسم المستخدم'),
          dlgField(p, 'كلمة المرور', obscure: true),
          dlgField(h, 'الهوست  http://example.com:8080', type: TextInputType.url),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('إلغاء')),
        FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: gold, foregroundColor: Colors.black),
          onPressed: () {
            if (h.text.trim().isEmpty || u.text.trim().isEmpty) return;
            Navigator.pop(
                dctx,
                Server(
                  old?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
                  n.text.trim().isEmpty ? h.text.trim() : n.text.trim(),
                  h.text.trim(),
                  u.text.trim(),
                  p.text.trim(),
                ));
          },
          child: const Text('حفظ'),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- favorites

final ValueNotifier<List<Item>> favs = ValueNotifier<List<Item>>([]);
String favKey = 'favs';

Future<void> loadFavs(String serverId) async {
  favKey = 'favs_$serverId';
  favs.value = [];
  try {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(favKey);
    if (raw != null) {
      final l = jsonDecode(raw) as List;
      favs.value = l.map((e) => Item.fromJson(Map<String, dynamic>.from(e))).toList();
    }
  } catch (_) {}
}

bool isFav(Item it) => favs.value.any((f) => f.type == it.type && f.id == it.id);

Future<void> toggleFav(Item it) async {
  final l = List<Item>.from(favs.value);
  if (isFav(it)) {
    l.removeWhere((f) => f.type == it.type && f.id == it.id);
  } else {
    l.add(it);
  }
  favs.value = l;
  final p = await SharedPreferences.getInstance();
  await p.setString(favKey, jsonEncode(l.map((e) => e.toJson()).toList()));
}

Widget favButton(Item it) => ValueListenableBuilder<List<Item>>(
      valueListenable: favs,
      builder: (_, __, ___) => IconButton(
        icon: Icon(isFav(it) ? Icons.star : Icons.star_border, color: gold),
        onPressed: () => toggleFav(it),
      ),
    );

void openItem(BuildContext ctx, Api api, Item it) {
  if (it.type == 'series') {
    Navigator.push(
        ctx, MaterialPageRoute(builder: (_) => SeriesPage(api: api, item: it)));
  } else if (it.type == 'live') {
    final u = api.live(it.id);
    Navigator.push(
        ctx,
        MaterialPageRoute(
            builder: (_) => PlayerPage(
                title: it.name,
                urls: [u, u.replaceAll('.m3u8', '.ts')],
                live: true)));
  } else {
    Navigator.push(
        ctx,
        MaterialPageRoute(
            builder: (_) => PlayerPage(
                title: it.name,
                urls: [api.movie(it.id, it.ext)],
                live: false)));
  }
}

// ---------------------------------------------------------------- splash

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});
  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 2400), () {
      if (mounted) {
        Navigator.pushReplacement(
            context, MaterialPageRoute(builder: (_) => const ServersPage()));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1A1608), bg, Color(0xFF05050A)]),
        ),
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 1400),
            curve: Curves.easeOutBack,
            builder: (_, t, child) => Opacity(
              opacity: t.clamp(0.0, 1.0).toDouble(),
              child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 130,
                height: 130,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: gold, width: 3),
                  color: cardColor,
                  boxShadow: const [
                    BoxShadow(color: Color(0x55D4AF37), blurRadius: 30, spreadRadius: 2)
                  ],
                ),
                child: const Text('👑', style: TextStyle(fontSize: 64)),
              ),
              const SizedBox(height: 24),
              const Text('القيصر',
                  style: TextStyle(
                      fontSize: 52, color: gold, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              const Text('مشغّل البث المباشر',
                  style: TextStyle(fontSize: 16, color: Colors.white60)),
              const SizedBox(height: 40),
              const SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(strokeWidth: 2, color: gold)),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- servers page

class ServersPage extends StatefulWidget {
  const ServersPage({super.key});
  @override
  State<ServersPage> createState() => _ServersPageState();
}

class _ServersPageState extends State<ServersPage> {
  List<Server> servers = [];
  bool loaded = false;
  String? busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    servers = await loadServers();
    if (mounted) setState(() => loaded = true);
  }

  Future<void> _add() async {
    final sv = await serverDialog(context);
    if (sv == null) return;
    servers.add(sv);
    await saveServers(servers);
    if (mounted) setState(() {});
  }

  Future<void> _edit(Server sv) async {
    final n = await serverDialog(context, sv);
    if (n == null) return;
    final i = servers.indexWhere((e) => e.id == sv.id);
    if (i >= 0) servers[i] = n;
    await saveServers(servers);
    if (mounted) setState(() {});
  }

  Future<void> _delete(Server sv) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: cardColor,
        title: const Text('حذف السيرفر'),
        content: Text('هل تريد حذف "${sv.name}"؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(dctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;
    servers.removeWhere((e) => e.id == sv.id);
    await saveServers(servers);
    final p = await SharedPreferences.getInstance();
    await p.remove('favs_${sv.id}');
    if (mounted) setState(() {});
  }

  Future<void> _open(Server sv) async {
    setState(() => busyId = sv.id);
    final api = await connectServer(context, sv);
    if (!mounted) return;
    setState(() => busyId = null);
    if (api != null) {
      Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => HomePage(api: api, server: sv)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('👑 القيصر', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: gold,
        foregroundColor: Colors.black,
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('إضافة سيرفر'),
      ),
      body: !loaded
          ? const Center(child: CircularProgressIndicator(color: gold))
          : servers.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(30),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('👑', style: TextStyle(fontSize: 64)),
                      const SizedBox(height: 12),
                      const Text('أهلاً بك في القيصر',
                          style: TextStyle(
                              fontSize: 24, color: gold, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      const Text('أضف أول سيرفر لتبدأ المشاهدة',
                          style: TextStyle(color: Colors.white60)),
                    ]),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.only(top: 8, bottom: 90),
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Text('اختر السيرفر',
                          style: TextStyle(color: Colors.white60)),
                    ),
                    ...servers.map((sv) => Card(
                          color: cardColor,
                          margin:
                              const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                          child: ListTile(
                            leading: const CircleAvatar(
                                backgroundColor: gold,
                                child: Icon(Icons.dns, color: Colors.black)),
                            title: Text(sv.name,
                                style: const TextStyle(fontWeight: FontWeight.bold)),
                            subtitle: Text(sv.host,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: busyId == sv.id
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: gold))
                                : PopupMenuButton<String>(
                                    onSelected: (v) =>
                                        v == 'edit' ? _edit(sv) : _delete(sv),
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(value: 'edit', child: Text('تعديل')),
                                      PopupMenuItem(value: 'delete', child: Text('حذف')),
                                    ],
                                  ),
                            onTap: busyId == null ? () => _open(sv) : null,
                          ),
                        )),
                  ],
                ),
    );
  }
}

// ---------------------------------------------------------------- home

class HomePage extends StatefulWidget {
  final Api api;
  final Server server;
  const HomePage({super.key, required this.api, required this.server});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int idx = 0;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    loadFavs(widget.server.id);
  }

  Future<void> _switch() async {
    final list = await loadServers();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: cardColor,
      builder: (sc) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text('تبديل السيرفر',
                style: TextStyle(
                    color: gold, fontSize: 18, fontWeight: FontWeight.bold)),
          ),
          ...list.map((sv) => ListTile(
                leading: Icon(
                    sv.id == widget.server.id ? Icons.check_circle : Icons.dns,
                    color: gold),
                title: Text(sv.name),
                subtitle: Text(sv.host, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () async {
                  Navigator.pop(sc);
                  if (sv.id == widget.server.id) return;
                  setState(() => busy = true);
                  final api = await connectServer(context, sv);
                  if (!mounted) return;
                  setState(() => busy = false);
                  if (api != null) {
                    Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(
                            builder: (_) => HomePage(api: api, server: sv)));
                  }
                },
              )),
          ListTile(
            leading: const Icon(Icons.settings, color: gold),
            title: const Text('إدارة السيرفرات / إضافة سيرفر'),
            onTap: () {
              Navigator.pop(sc);
              Navigator.pushReplacement(context,
                  MaterialPageRoute(builder: (_) => const ServersPage()));
            },
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('👑 القيصر', style: TextStyle(fontWeight: FontWeight.bold)),
          Text(widget.server.name,
              style: const TextStyle(fontSize: 11, color: Colors.white70)),
        ]),
        actions: [
          IconButton(
            icon: const Icon(Icons.swap_horiz),
            tooltip: 'تبديل السيرفر',
            onPressed: busy ? null : _switch,
          ),
        ],
        bottom: busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(color: gold, minHeight: 3))
            : null,
      ),
      body: IndexedStack(index: idx, children: [
        SectionPage(api: widget.api, type: 'live'),
        SectionPage(api: widget.api, type: 'movie'),
        SectionPage(api: widget.api, type: 'series'),
        FavoritesPage(api: widget.api),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: idx,
        backgroundColor: cardColor,
        indicatorColor: gold,
        onDestinationSelected: (i) => setState(() => idx = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.live_tv), label: 'مباشر'),
          NavigationDestination(icon: Icon(Icons.movie), label: 'أفلام'),
          NavigationDestination(icon: Icon(Icons.video_library), label: 'مسلسلات'),
          NavigationDestination(icon: Icon(Icons.star), label: 'المفضلة'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- section

class SectionPage extends StatefulWidget {
  final Api api;
  final String type; // live | movie | series
  const SectionPage({super.key, required this.api, required this.type});
  @override
  State<SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<SectionPage> {
  List<Item> items = [];
  List<Map<String, String>> cats = [];
  String cat = '';
  String q = '';
  bool loading = true;
  String? err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      err = null;
    });
    try {
      final t = widget.type;
      final catAct = t == 'live'
          ? 'get_live_categories'
          : t == 'movie'
              ? 'get_vod_categories'
              : 'get_series_categories';
      final itAct = t == 'live'
          ? 'get_live_streams'
          : t == 'movie'
              ? 'get_vod_streams'
              : 'get_series';
      final res = await Future.wait([widget.api.get(catAct), widget.api.get(itAct)]);
      final cl = res[0];
      final il = res[1];
      cats = (cl is List ? cl : [])
          .map<Map<String, String>>(
              (c) => {'id': s(c['category_id']), 'name': s(c['category_name'])})
          .toList();
      items = (il is List ? il : []).map<Item>((m) => parseItem(t, m)).toList();
    } catch (e) {
      err = 'تعذر تحميل البيانات';
    }
    if (mounted) setState(() => loading = false);
  }

  Widget _chip(String n, String id) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: ChoiceChip(
          label: Text(n),
          selected: cat == id,
          selectedColor: gold,
          labelStyle: TextStyle(color: cat == id ? Colors.black : Colors.white),
          onSelected: (_) => setState(() => cat = id),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final f = items
        .where((i) =>
            (cat.isEmpty || i.cat == cat) &&
            (q.isEmpty || i.name.toLowerCase().contains(q.toLowerCase())))
        .toList();

    Widget body;
    if (loading) {
      body = const Center(child: CircularProgressIndicator(color: gold));
    } else if (err != null) {
      body = Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(err!),
        const SizedBox(height: 10),
        FilledButton(onPressed: _load, child: const Text('إعادة المحاولة')),
      ]));
    } else if (f.isEmpty) {
      body = const Center(child: Text('لا توجد نتائج'));
    } else if (widget.type == 'live') {
      body = ListView.builder(
        itemCount: f.length,
        itemBuilder: (_, i) {
          final it = f[i];
          return ListTile(
            leading: SizedBox(
                width: 44,
                height: 44,
                child: poster(it.icon, fit: BoxFit.contain)),
            title: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: favButton(it),
            onTap: () => openItem(context, widget.api, it),
          );
        },
      );
    } else {
      body = GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            childAspectRatio: 0.6,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8),
        itemCount: f.length,
        itemBuilder: (_, i) {
          final it = f[i];
          return GestureDetector(
            onTap: () => openItem(context, widget.api, it),
            child: Container(
              decoration: BoxDecoration(
                  color: cardColor, borderRadius: BorderRadius.circular(10)),
              clipBehavior: Clip.antiAlias,
              child: Stack(children: [
                Column(children: [
                  Expanded(child: SizedBox.expand(child: poster(it.icon))),
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: Text(it.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12)),
                  ),
                ]),
                Positioned(top: 0, left: 0, child: favButton(it)),
              ]),
            ),
          );
        },
      );
    }

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
        child: TextField(
          onChanged: (v) => setState(() => q = v),
          decoration: InputDecoration(
            hintText: 'بحث...',
            prefixIcon: const Icon(Icons.search),
            filled: true,
            fillColor: cardColor,
            isDense: true,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none),
          ),
        ),
      ),
      SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          children: [
            _chip('الكل', ''),
            ...cats.map((c) => _chip(c['name']!, c['id']!)),
          ],
        ),
      ),
      Expanded(child: body),
    ]);
  }
}

// ---------------------------------------------------------------- favorites

class FavoritesPage extends StatelessWidget {
  final Api api;
  const FavoritesPage({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Item>>(
      valueListenable: favs,
      builder: (_, list, __) {
        if (list.isEmpty) {
          return const Center(child: Text('لم تضف أي مفضلة بعد ⭐'));
        }
        return ListView.builder(
          itemCount: list.length,
          itemBuilder: (_, i) {
            final it = list[i];
            final label = it.type == 'live'
                ? 'قناة'
                : it.type == 'movie'
                    ? 'فيلم'
                    : 'مسلسل';
            return ListTile(
              leading: SizedBox(
                  width: 44,
                  height: 44,
                  child: poster(it.icon, fit: BoxFit.contain)),
              title: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(label, style: const TextStyle(color: gold)),
              trailing: favButton(it),
              onTap: () => openItem(context, api, it),
            );
          },
        );
      },
    );
  }
}

// ---------------------------------------------------------------- series

class SeriesPage extends StatefulWidget {
  final Api api;
  final Item item;
  const SeriesPage({super.key, required this.api, required this.item});
  @override
  State<SeriesPage> createState() => _SeriesPageState();
}

class _SeriesPageState extends State<SeriesPage> {
  Map<String, List> seasons = {};
  String plot = '';
  bool loading = true;
  String? err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await widget.api
          .get('get_series_info', '&series_id=${widget.item.id}');
      final eps = d['episodes'];
      final m = <String, List>{};
      if (eps is Map) {
        eps.forEach((k, v) => m[s(k)] = List.from(v));
      } else if (eps is List) {
        for (int i = 0; i < eps.length; i++) {
          m['${i + 1}'] = List.from(eps[i]);
        }
      }
      final keys = m.keys.toList()
        ..sort((a, b) => (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0));
      seasons = {for (final k in keys) k: m[k]!};
      final info = d['info'];
      plot = info is Map ? s(info['plot']) : '';
    } catch (e) {
      err = 'تعذر تحميل الحلقات';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [favButton(widget.item)],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator(color: gold))
          : err != null
              ? Center(child: Text(err!))
              : ListView(children: [
                  if (widget.item.icon.isNotEmpty)
                    SizedBox(height: 220, child: poster(widget.item.icon)),
                  if (plot.isNotEmpty)
                    Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(plot, style: const TextStyle(height: 1.5))),
                  ...seasons.entries.map((e) => ExpansionTile(
                        title: Text('الموسم ${e.key}',
                            style: const TextStyle(color: gold)),
                        initiallyExpanded: seasons.length == 1,
                        children: e.value.map<Widget>((ep) {
                          final ext = s(ep['container_extension']).isEmpty
                              ? 'mp4'
                              : s(ep['container_extension']);
                          final title =
                              '${s(ep['episode_num'])} - ${s(ep['title'])}';
                          return ListTile(
                            leading: const Icon(Icons.play_circle, color: gold),
                            title: Text(title,
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => PlayerPage(
                                        title: '${widget.item.name}  ${s(ep['episode_num'])}',
                                        urls: [widget.api.episode(s(ep['id']), ext)],
                                        live: false))),
                          );
                        }).toList(),
                      )),
                ]),
    );
  }
}

// ---------------------------------------------------------------- player

class PlayerPage extends StatefulWidget {
  final String title;
  final List<String> urls;
  final bool live;
  const PlayerPage(
      {super.key, required this.title, required this.urls, required this.live});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? c;
  bool show = true, full = false, failed = false;
  double vol = 1.0, prevVol = 1.0;
  Timer? hideT;

  @override
  void initState() {
    super.initState();
    _start(0);
  }

  Future<void> _start(int i) async {
    final ctl = VideoPlayerController.networkUrl(Uri.parse(widget.urls[i]));
    try {
      await ctl.initialize();
      if (!mounted) {
        ctl.dispose();
        return;
      }
      ctl.addListener(() {
        if (mounted) setState(() {});
      });
      await ctl.setVolume(vol);
      await ctl.play();
      setState(() => c = ctl);
      _autoHide();
    } catch (e) {
      ctl.dispose();
      if (!mounted) return;
      if (i + 1 < widget.urls.length) {
        _start(i + 1);
      } else {
        setState(() => failed = true);
      }
    }
  }

  void _autoHide() {
    hideT?.cancel();
    hideT = Timer(const Duration(seconds: 5), () {
      if (mounted && (c?.value.isPlaying ?? false)) setState(() => show = false);
    });
  }

  void _tap() {
    setState(() => show = !show);
    if (show) _autoHide();
  }

  void _setVol(double x) {
    vol = x;
    c?.setVolume(x);
    setState(() {});
    _autoHide();
  }

  void _toggleMute() {
    if (vol > 0) {
      prevVol = vol;
      _setVol(0);
    } else {
      _setVol(prevVol > 0 ? prevVol : 1.0);
    }
  }

  Future<void> _toggleFull() async {
    full = !full;
    if (full) {
      await SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    hideT?.cancel();
    c?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp])
        .then((_) => SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    super.dispose();
  }

  Widget _controls() {
    final ctl = c;
    final v = ctl?.value;
    final ready = ctl != null && v != null && v.isInitialized;
    final dur = (ready && v.duration.inMilliseconds > 0) ? v.duration.inMilliseconds : 1;
    final volIcon = vol == 0
        ? Icons.volume_off
        : vol < 0.5
            ? Icons.volume_down
            : Icons.volume_up;

    return Container(
      color: Colors.black45,
      child: SafeArea(
        child: Column(children: [
          Row(children: [
            IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.pop(context)),
            Expanded(
                child: Text(widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, color: Colors.white))),
          ]),
          const Spacer(),
          if (ready)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (!widget.live)
                IconButton(
                  iconSize: 40,
                  color: Colors.white,
                  icon: const Icon(Icons.replay_10),
                  onPressed: () {
                    final ms = (v.position.inMilliseconds - 10000).clamp(0, dur).toInt();
                    ctl.seekTo(Duration(milliseconds: ms));
                    _autoHide();
                  },
                ),
              IconButton(
                iconSize: 60,
                color: gold,
                icon: Icon(v.isPlaying ? Icons.pause_circle : Icons.play_circle),
                onPressed: () {
                  if (v.isPlaying) {
                    ctl.pause();
                  } else {
                    ctl.play();
                  }
                  _autoHide();
                },
              ),
              if (!widget.live)
                IconButton(
                  iconSize: 40,
                  color: Colors.white,
                  icon: const Icon(Icons.forward_10),
                  onPressed: () {
                    final ms = (v.position.inMilliseconds + 10000).clamp(0, dur).toInt();
                    ctl.seekTo(Duration(milliseconds: ms));
                    _autoHide();
                  },
                ),
            ]),
          const Spacer(),
          if (!widget.live && ready)
            Row(children: [
              const SizedBox(width: 10),
              Text(fmt(v.position), style: const TextStyle(color: Colors.white)),
              Expanded(
                child: Slider(
                  activeColor: gold,
                  value: v.position.inMilliseconds.clamp(0, dur).toDouble(),
                  max: dur.toDouble(),
                  onChanged: (x) => ctl.seekTo(Duration(milliseconds: x.toInt())),
                ),
              ),
              Text(fmt(v.duration), style: const TextStyle(color: Colors.white)),
              const SizedBox(width: 10),
            ]),
          Row(children: [
            IconButton(
                color: Colors.white,
                icon: Icon(volIcon, size: 28),
                onPressed: _toggleMute),
            SizedBox(
              width: 140,
              child: Slider(
                activeColor: gold,
                value: vol,
                min: 0.0,
                max: 1.0,
                onChanged: _setVol,
              ),
            ),
            if (widget.live)
              const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text('● مباشر', style: TextStyle(color: Colors.redAccent))),
            const Spacer(),
            IconButton(
              color: Colors.white,
              icon: Icon(full ? Icons.fullscreen_exit : Icons.fullscreen, size: 30),
              onPressed: _toggleFull,
            ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctl = c;
    final v = ctl?.value;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: Stack(children: [
          Positioned.fill(
            child: Center(
              child: (ctl != null && v != null && v.isInitialized)
                  ? AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(ctl))
                  : const SizedBox(),
            ),
          ),
          if (failed)
            Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('تعذر تشغيل هذا المحتوى',
                    style: TextStyle(color: Colors.white)),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () {
                    setState(() => failed = false);
                    _start(0);
                  },
                  child: const Text('إعادة المحاولة'),
                ),
              ]),
            )
          else if (ctl == null || (v != null && v.isBuffering))
            const Center(child: CircularProgressIndicator(color: gold)),
          if (show) Positioned.fill(child: _controls()),
        ]),
      ),
    );
  }
}
