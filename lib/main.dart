import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const kAppName = 'Dossiê';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  runApp(DossieApp(prefs: prefs));
}
abstract final class AppColors {
  static const seed = Color(0xFF4F46E5);
  static const pdf = Color(0xFFE5484D);
  static const lightBg = Color(0xFFF5F6FA);
  static const darkBg = Color(0xFF0F1115);
}

abstract final class AppRadius {
  static const card = 20.0;
  static const field = 14.0;
}

ThemeData _tema(Brightness b) {
  final dark = b == Brightness.dark;
  final cs = ColorScheme.fromSeed(
    seedColor: AppColors.seed,
    brightness: b,
    surface: dark ? const Color(0xFF181B21) : Colors.white,
  );
  final bg = dark ? AppColors.darkBg : AppColors.lightBg;
  final borda = BorderSide(color: cs.outlineVariant);
  return ThemeData(
    colorScheme: cs,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      foregroundColor: cs.onSurface,
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: cs.surface),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: cs.surface,
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: borda),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.field),
          borderSide: borda),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

class DossieApp extends StatefulWidget {
  const DossieApp({super.key, required this.prefs});
  final SharedPreferences prefs;

  @override
  State<DossieApp> createState() => _DossieAppState();
}

class _DossieAppState extends State<DossieApp> {
  late ThemeMode _modo = ThemeMode.values.firstWhere(
    (m) => m.name == widget.prefs.getString('tema'),
    orElse: () => ThemeMode.system,
  );

  void _mudarTema(ThemeMode m) {
    setState(() => _modo = m);
    widget.prefs.setString('tema', m.name);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kAppName,
      debugShowCheckedModeBanner: false,
      theme: _tema(Brightness.light),
      darkTheme: _tema(Brightness.dark),
      themeMode: _modo,
      home: WalletPage(modo: _modo, onMudarTema: _mudarTema),
    );
  }
}
class Documento {
  Documento({
    required this.id,
    required this.nome,
    required this.arquivo,
    required this.criadoEm,
    required this.tamanho,
  });

  final String id;
  String nome;
  final String arquivo;
  final DateTime criadoEm;
  final int tamanho;

  String get dataCurta {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(criadoEm.day)}/${two(criadoEm.month)}/${two(criadoEm.year % 100)}';
  }

  String get tamanhoFmt {
    final kb = tamanho / 1024;
    return kb < 1024
        ? '${kb.toStringAsFixed(0)} KB'
        : '${(kb / 1024).toStringAsFixed(1)} MB';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'nome': nome,
        'arquivo': arquivo,
        'criadoEm': criadoEm.toIso8601String(),
        'tamanho': tamanho,
      };

  factory Documento.fromJson(Map<String, dynamic> j) => Documento(
        id: j['id'] as String,
        nome: j['nome'] as String,
        arquivo: j['arquivo'] as String,
        criadoEm:
            DateTime.tryParse(j['criadoEm'] as String? ?? '') ?? DateTime.now(),
        tamanho: (j['tamanho'] as num?)?.toInt() ?? 0,
      );
}
class Repositorio {
  late Directory _dir;
  File get _index => File('${_dir.path}/index.json');

  Future<void> init() async {
    final base = await getApplicationDocumentsDirectory();
    _dir = Directory('${base.path}/carteira');
    if (!await _dir.exists()) await _dir.create(recursive: true);
  }

  String caminho(Documento d) => '${_dir.path}/${d.arquivo}';

  Future<List<Documento>> listar() async {
    if (!await _index.exists()) return [];
    final raw = jsonDecode(await _index.readAsString());
    if (raw is! List) return [];
    return raw
        .map((e) => Documento.fromJson(e as Map<String, dynamic>))
        .where((d) =>
            RegExp(r'^[0-9a-f-]{36}\.pdf$').hasMatch(d.arquivo) &&
            File(caminho(d)).existsSync())
        .toList();
  }

  Future<void> salvar(List<Documento> docs) async {
    final tmp = File('${_index.path}.tmp');
    await tmp.writeAsString(jsonEncode(docs.map((d) => d.toJson()).toList()));
    await tmp.rename(_index.path);
  }

  Future<Documento> adicionar(
      List<Documento> atuais, String nome, String origem) async {
    final id = const Uuid().v4();
    final copia = await File(origem).copy('${_dir.path}/$id.pdf');
    final doc = Documento(
      id: id,
      nome: nome,
      arquivo: '$id.pdf',
      criadoEm: DateTime.now(),
      tamanho: await copia.length(),
    );
    await salvar([doc, ...atuais]);
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {}
    return doc;
  }

  Future<void> remover(List<Documento> todos, Documento d) async {
    await salvar(todos.where((x) => x.id != d.id).toList());
    final f = File(caminho(d));
    if (await f.exists()) await f.delete();
  }
}

String _nomeSeguro(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

Future<void> compartilharDocs(Repositorio repo, List<Documento> docs) =>
    SharePlus.instance.share(ShareParams(
      files: [
        for (final d in docs)
          XFile(repo.caminho(d), mimeType: 'application/pdf'),
      ],
      fileNameOverrides: [for (final d in docs) '${_nomeSeguro(d.nome)}.pdf'],
    ));
class WalletPage extends StatefulWidget {
  const WalletPage({super.key, required this.modo, required this.onMudarTema});
  final ThemeMode modo;
  final ValueChanged<ThemeMode> onMudarTema;

  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage> {
  final _repo = Repositorio();
  List<Documento> _docs = [];
  final Set<String> _selecionados = {};
  String _busca = '';
  bool _carregando = true;
  String? _erro;
  bool _compartilhando = false;

  bool get _modoSelecao => _selecionados.isNotEmpty;

  static const _canal = MethodChannel('dossie/pdf');

  @override
  void initState() {
    super.initState();
    _canal.setMethodCallHandler((call) async {
      if (call.method == 'abrir' && call.arguments is Map) {
        _abrirExterno(Map<String, dynamic>.from(call.arguments as Map));
      }
    });
    _iniciar();
  }

  Future<void> _iniciar() async {
    await _carregar();
    if (!Platform.isAndroid) return;
    try {
      final pdf = await _canal.invokeMapMethod<String, dynamic>('inicial');
      if (pdf != null) _abrirExterno(pdf);
    } on PlatformException catch (_) {
      _aviso('Não foi possível abrir o PDF recebido.', erro: true);
    }
  }

  void _abrirExterno(Map<String, dynamic> pdf) {
    final caminho = pdf['caminho'];
    if (caminho is! String || !mounted) return;
    final nome = (pdf['nome'] as String? ?? 'Documento')
        .replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
    Navigator.of(context).popUntil((r) => r.isFirst);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => VisualizadorPage(
        titulo: nome,
        caminho: caminho,
        onCompartilhar: () => _compartilharExterno(caminho, nome),
        onSalvar: () => _salvarExterno(caminho, nome),
      ),
    ));
  }

  Future<void> _compartilharExterno(String caminho, String nome) async {
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile(caminho, mimeType: 'application/pdf')],
        fileNameOverrides: ['${_nomeSeguro(nome)}.pdf'],
      ));
    } catch (_) {
      _aviso('Não foi possível compartilhar.', erro: true);
    }
  }

  Future<bool> _salvarExterno(String caminho, String sugestao) async {
    final nome = await showDialog<String>(
      context: context,
      builder: (_) =>
          _RenomearDialog(inicial: sugestao, titulo: 'Salvar no Dossiê'),
    );
    if (nome == null) return false;
    try {
      final doc = await _repo.adicionar(_docs, nome, caminho);
      setState(() => _docs = [doc, ..._docs]);
      _aviso('"${doc.nome}" salvo no Dossiê');
      return true;
    } catch (_) {
      _aviso('Não foi possível salvar o PDF. Tente novamente.', erro: true);
      return false;
    }
  }

  Future<void> _carregar() async {
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      await _repo.init();
      final docs = await _repo.listar();
      if (mounted) setState(() => _docs = docs);
    } catch (_) {
      if (mounted) {
        setState(() => _erro = 'Não foi possível abrir seus documentos.');
      }
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  List<Documento> get _filtrados {
    final q = _busca.trim().toLowerCase();
    if (q.isEmpty) return _docs;
    return _docs.where((d) => d.nome.toLowerCase().contains(q)).toList();
  }

  void _aviso(String msg, {bool erro = false}) {
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg, style: erro ? TextStyle(color: cs.onError) : null),
        backgroundColor: erro ? cs.error : null,
      ));
  }

  Future<void> _novo() async {
    final res = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const NovoDocumentoSheet(),
    );
    if (res == null) return;
    try {
      final doc = await _repo.adicionar(_docs, res.$1, res.$2);
      setState(() => _docs = [doc, ..._docs]);
      _aviso('"${doc.nome}" adicionado');
    } catch (_) {
      _aviso('Não foi possível salvar o PDF. Tente novamente.', erro: true);
    }
  }

  void _abrir(Documento d) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => VisualizadorPage(
        titulo: d.nome,
        caminho: _repo.caminho(d),
        onCompartilhar: () => _compartilhar([d]),
      ),
    ));
  }

  Future<void> _compartilhar(List<Documento> docs) async {
    if (_compartilhando || docs.isEmpty) return;
    setState(() => _compartilhando = true);
    try {
      await compartilharDocs(_repo, docs);
      if (mounted) setState(_selecionados.clear);
    } catch (_) {
      _aviso('Não foi possível compartilhar.', erro: true);
    } finally {
      if (mounted) setState(() => _compartilhando = false);
    }
  }

  Future<void> _renomear(Documento d) async {
    final nome = await showDialog<String>(
      context: context,
      builder: (_) => _RenomearDialog(inicial: d.nome),
    );
    if (nome == null || nome == d.nome) return;
    final antigo = d.nome;
    setState(() => d.nome = nome);
    try {
      await _repo.salvar(_docs);
    } catch (_) {
      setState(() => d.nome = antigo);
      _aviso('Não foi possível renomear.', erro: true);
    }
  }

  Future<void> _excluir(Documento d) async {
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir documento?'),
        content: Text('"${d.nome}" será apagado deste aparelho.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: cs.error,
                foregroundColor: cs.onError,
                minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.remover(_docs, d);
      setState(() {
        _docs.removeWhere((x) => x.id == d.id);
        _selecionados.remove(d.id);
      });
      _aviso('Documento excluído');
    } catch (_) {
      _aviso('Não foi possível excluir.', erro: true);
    }
  }

  void _alternar(Documento d) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selecionados.remove(d.id)) _selecionados.add(d.id);
    });
  }

  void _menu(Documento d) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        void go(VoidCallback f) {
          Navigator.pop(ctx);
          f();
        }

        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(d.nome,
                  style: Theme.of(ctx).textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
            ),
            ListTile(
                leading: const Icon(Icons.visibility_outlined),
                title: const Text('Abrir'),
                onTap: () => go(() => _abrir(d))),
            ListTile(
                leading: const Icon(Icons.ios_share),
                title: const Text('Compartilhar'),
                onTap: () => go(() => _compartilhar([d]))),
            ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: const Text('Selecionar vários'),
                onTap: () => go(() => _alternar(d))),
            ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Renomear'),
                onTap: () => go(() => _renomear(d))),
            ListTile(
                leading: Icon(Icons.delete_outline, color: cs.error),
                title: Text('Excluir', style: TextStyle(color: cs.error)),
                onTap: () => go(() => _excluir(d))),
            const SizedBox(height: 8),
          ]),
        );
      },
    );
  }

  void _escolherTema() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Aparência', style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 16),
              SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                style:
                    SegmentedButton.styleFrom(minimumSize: const Size(48, 52)),
                segments: const [
                  ButtonSegment(
                      value: ThemeMode.light,
                      icon: Icon(Icons.light_mode_outlined),
                      label: Text('Claro')),
                  ButtonSegment(
                      value: ThemeMode.dark,
                      icon: Icon(Icons.dark_mode_outlined),
                      label: Text('Escuro')),
                  ButtonSegment(
                      value: ThemeMode.system,
                      icon: Icon(Icons.brightness_auto_outlined),
                      label: Text('Sistema')),
                ],
                selected: {widget.modo},
                onSelectionChanged: (s) {
                  widget.onMudarTema(s.first);
                  Navigator.pop(ctx);
                },
              ),
              const SizedBox(height: 28),
              const _CriadoPor(),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_modoSelecao,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selecionados.clear);
      },
      child: Scaffold(
        body: SafeArea(bottom: false, child: _corpo()),
        floatingActionButton: _fab(),
      ),
    );
  }

  Widget? _fab() {
    if (_carregando || _erro != null || _docs.isEmpty) return null;
    if (_modoSelecao) {
      return FloatingActionButton.extended(
        onPressed: _compartilhando
            ? null
            : () => _compartilhar(
                _docs.where((d) => _selecionados.contains(d.id)).toList()),
        icon: _compartilhando
            ? const SizedBox.square(
                dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.ios_share),
        label: Text('Compartilhar (${_selecionados.length})'),
      );
    }
    return FloatingActionButton.extended(
      onPressed: _novo,
      icon: const Icon(Icons.add),
      label: const Text('Adicionar'),
    );
  }

  Widget _cabecalho() {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    if (_modoSelecao) {
      final todos = _filtrados.isNotEmpty &&
          _filtrados.every((d) => _selecionados.contains(d.id));
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          IconButton(
            tooltip: 'Cancelar seleção',
            icon: const Icon(Icons.close),
            onPressed: () => setState(_selecionados.clear),
          ),
          Expanded(
            child: Text(
              _selecionados.length == 1
                  ? '1 selecionado'
                  : '${_selecionados.length} selecionados',
              style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: () => setState(() {
              todos
                  ? _selecionados.clear()
                  : _selecionados.addAll(_filtrados.map((d) => d.id));
            }),
            child: Text(todos ? 'Limpar' : 'Todos'),
          ),
        ]),
      );
    }
    final n = _docs.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 8, 8),
      child: Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(kAppName,
                style: tt.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800, letterSpacing: -0.5)),
            const SizedBox(height: 2),
            Text(
              n == 0
                  ? 'Seus documentos, só no seu aparelho'
                  : '$n ${n == 1 ? 'documento' : 'documentos'} · salvos só neste aparelho',
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ]),
        ),
        if (n > 0)
          IconButton(
            tooltip: 'Selecionar para compartilhar',
            icon: const Icon(Icons.checklist_rtl),
            onPressed: () => _alternar(
                _filtrados.isNotEmpty ? _filtrados.first : _docs.first),
          ),
        IconButton(
          tooltip: 'Ajustes',
          icon: const Icon(Icons.tune),
          onPressed: _escolherTema,
        ),
      ]),
    );
  }

  Widget _comCabecalho(Widget filho) =>
      Column(children: [_cabecalho(), Expanded(child: filho)]);

  Widget _corpo() {
    if (_carregando) {
      return _comCabecalho(const Center(child: CircularProgressIndicator()));
    }
    if (_erro != null) {
      return _comCabecalho(_Estado(
        icone: Icons.error_outline,
        titulo: _erro!,
        acao: FilledButton(
            onPressed: _carregar, child: const Text('Tentar novamente')),
      ));
    }
    if (_docs.isEmpty) {
      return _comCabecalho(_Estado(
        icone: Icons.folder_copy_outlined,
        titulo: 'Nenhum documento ainda',
        texto: 'Guarde RG, CNH, comprovantes e outros PDFs.\n'
            'Nada sai do seu aparelho sem você compartilhar.',
        acao: FilledButton.icon(
          onPressed: _novo,
          icon: const Icon(Icons.add),
          label: const Text('Adicionar documento'),
        ),
      ));
    }
    final lista = _filtrados;
    final largura = MediaQuery.sizeOf(context).width;
    final colunas = largura >= 900 ? 4 : largura >= 600 ? 3 : 2;
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(child: _cabecalho()),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: TextField(
            onChanged: (v) => setState(() => _busca = v),
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: 'Buscar documento',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
      ),
      if (lista.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: _Estado(
              icone: Icons.search_off,
              titulo: 'Nada encontrado para "${_busca.trim()}"'),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: colunas,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: 0.68,
            ),
            itemCount: lista.length,
            itemBuilder: (_, i) {
              final d = lista[i];
              return DocumentoCard(
                key: ValueKey(d.id),
                doc: d,
                caminho: _repo.caminho(d),
                selecionado: _selecionados.contains(d.id),
                modoSelecao: _modoSelecao,
                onTap: () => _modoSelecao ? _alternar(d) : _abrir(d),
                onLongPress: () => _alternar(d),
                onMenu: () => _menu(d),
              );
            },
          ),
        ),
    ]);
  }
}
class DocumentoCard extends StatelessWidget {
  const DocumentoCard({
    super.key,
    required this.doc,
    required this.caminho,
    required this.selecionado,
    required this.modoSelecao,
    required this.onTap,
    required this.onLongPress,
    required this.onMenu,
  });

  final Documento doc;
  final String caminho;
  final bool selecionado;
  final bool modoSelecao;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final radius = BorderRadius.circular(AppRadius.card);
    final dur = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);

    return Semantics(
      label: '${doc.nome}, PDF, ${doc.tamanhoFmt}',
      selected: modoSelecao ? selecionado : null,
      child: AnimatedScale(
        scale: selecionado ? 0.96 : 1,
        duration: dur,
        child: Material(
          color: cs.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: selecionado ? cs.primary : cs.outlineVariant,
              width: selecionado ? 2.5 : 1,
            ),
          ),
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(fit: StackFit.expand, children: [
                    _Capa(caminho: caminho),
                    Positioned(
                      left: 10,
                      top: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.pdf,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text('PDF',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5)),
                      ),
                    ),
                    if (modoSelecao)
                      Positioned(
                        right: 10,
                        top: 10,
                        child: AnimatedContainer(
                          duration: dur,
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: selecionado ? cs.primary : cs.surface,
                            border: Border.all(
                                color: selecionado ? cs.primary : cs.outline,
                                width: 2),
                          ),
                          child: selecionado
                              ? Icon(Icons.check, size: 18, color: cs.onPrimary)
                              : null,
                        ),
                      ),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 0, 8),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(doc.nome,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text('${doc.tamanhoFmt} · ${doc.dataCurta}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    if (!modoSelecao)
                      IconButton(
                        tooltip: 'Mais opções',
                        icon: const Icon(Icons.more_vert),
                        onPressed: onMenu,
                      )
                    else
                      const SizedBox(width: 12, height: 48),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
class _Capa extends StatelessWidget {
  const _Capa({required this.caminho});
  final String caminho;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback = ColoredBox(
      color: cs.surfaceContainerHighest,
      child: Icon(Icons.picture_as_pdf_outlined,
          size: 40, color: cs.onSurfaceVariant),
    );
    return ColoredBox(
      color: cs.surfaceContainerHigh,
      child: PdfDocumentViewBuilder.file(
        caminho,
        loadingBuilder: (_) => fallback,
        errorBuilder: (_, _, _) => fallback,
        builder: (context, document) => document == null
            ? fallback
            : PdfPageView(
                document: document,
                pageNumber: 1,
                maximumDpi: 110,
                alignment: Alignment.topCenter,
                backgroundColor: Colors.white,
              ),
      ),
    );
  }
}

class _CriadoPor extends StatelessWidget {
  const _CriadoPor();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Semantics(
      label: 'Criado por Quiabo Vegano',
      child: ExcludeSemantics(
        child: Column(children: [
          Text('Criado por',
              style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 10),
          Image.asset('assets/quiabo_vegano.png',
              height: 72, fit: BoxFit.contain),
        ]),
      ),
    );
  }
}

class _Estado extends StatelessWidget {
  const _Estado(
      {required this.icone, required this.titulo, this.texto, this.acao});
  final IconData icone;
  final String titulo;
  final String? texto;
  final Widget? acao;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [cs.primaryContainer, cs.tertiaryContainer],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(28),
            ),
            child: Icon(icone, size: 44, color: cs.onPrimaryContainer),
          ),
          const SizedBox(height: 24),
          Text(titulo,
              textAlign: TextAlign.center,
              style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          if (texto != null) ...[
            const SizedBox(height: 8),
            Text(texto!,
                textAlign: TextAlign.center,
                style: tt.bodyLarge?.copyWith(color: cs.onSurfaceVariant)),
          ],
          if (acao != null) ...[const SizedBox(height: 28), acao!],
        ]),
      ),
    );
  }
}
class VisualizadorPage extends StatefulWidget {
  const VisualizadorPage({
    super.key,
    required this.titulo,
    required this.caminho,
    required this.onCompartilhar,
    this.onSalvar,
  });
  final String titulo;
  final String caminho;
  final VoidCallback onCompartilhar;
  final Future<bool> Function()? onSalvar;

  @override
  State<VisualizadorPage> createState() => _VisualizadorPageState();
}

class _VisualizadorPageState extends State<VisualizadorPage> {
  int? _pagina;
  int? _total;
  bool _salvando = false;
  bool _salvo = false;

  Future<void> _salvar() async {
    if (_salvando || _salvo) return;
    setState(() => _salvando = true);
    try {
      final ok = await widget.onSalvar!();
      if (mounted && ok) setState(() => _salvo = true);
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Voltar',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(widget.titulo,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.onSalvar != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: _salvo
                  ? const TextButton(
                      onPressed: null,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.check, size: 18),
                        SizedBox(width: 6),
                        Text('Salvo'),
                      ]),
                    )
                  : FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 44)),
                      onPressed: _salvando ? null : _salvar,
                      icon: _salvando
                          ? const SizedBox.square(
                              dimension: 16,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.bookmark_add_outlined, size: 18),
                      label: const Text('Salvar'),
                    ),
            ),
          IconButton(
            tooltip: 'Compartilhar',
            icon: const Icon(Icons.ios_share),
            onPressed: widget.onCompartilhar,
          ),
        ],
      ),
      body: Stack(children: [
        PdfViewer.file(
          widget.caminho,
          params: PdfViewerParams(
            backgroundColor: cs.surfaceContainer,
            onViewerReady: (doc, _) =>
                setState(() => _total = doc.pages.length),
            onPageChanged: (p) => setState(() => _pagina = p),
          ),
        ),
        if (_total != null && _total! > 1)
          Positioned(
            bottom: 24,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.inverseSurface.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text('${_pagina ?? 1} / $_total',
                    style: TextStyle(
                        color: cs.onInverseSurface,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          ),
      ]),
    );
  }
}
class NovoDocumentoSheet extends StatefulWidget {
  const NovoDocumentoSheet({super.key});

  @override
  State<NovoDocumentoSheet> createState() => _NovoDocumentoSheetState();
}

class _NovoDocumentoSheetState extends State<NovoDocumentoSheet> {
  final _nome = TextEditingController();
  String? _caminho;
  String? _arquivoNome;
  bool _escolhendo = false;

  bool get _valido => _nome.text.trim().isNotEmpty && _caminho != null;

  Future<void> _escolher() async {
    if (_escolhendo) return;
    setState(() => _escolhendo = true);
    try {
      final r = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      final f = r.isEmpty ? null : r.first;
      if (f == null || f.path == null) return;
      setState(() {
        _caminho = f.path;
        _arquivoNome = f.name;
        if (_nome.text.trim().isEmpty) {
          _nome.text =
              f.name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
        }
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Não foi possível abrir o arquivo.')));
      }
    } finally {
      if (mounted) setState(() => _escolhendo = false);
    }
  }

  @override
  void dispose() {
    _nome.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final escolhido = _caminho != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Novo documento',
                style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            Material(
              color: escolhido ? cs.primaryContainer : cs.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                    color: escolhido ? cs.primary : cs.outlineVariant),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _escolher,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 76),
                  padding: const EdgeInsets.all(16),
                  child: Row(children: [
                    Icon(
                        escolhido
                            ? Icons.picture_as_pdf
                            : Icons.upload_file_outlined,
                        color: escolhido ? AppColors.pdf : cs.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _arquivoNome ?? 'Escolher arquivo PDF',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tt.titleSmall,
                      ),
                    ),
                    if (_escolhendo)
                      const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                    else if (escolhido)
                      Text('Trocar', style: TextStyle(color: cs.primary)),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nome,
              onChanged: (_) => setState(() {}),
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Nome do documento',
                hintText: 'Ex.: CNH, RG, Comprovante de residência',
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _valido
                  ? () =>
                      Navigator.pop(context, (_nome.text.trim(), _caminho!))
                  : null,
              child: const Text('Salvar no Dossiê'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RenomearDialog extends StatefulWidget {
  const _RenomearDialog({required this.inicial, this.titulo = 'Renomear'});
  final String inicial;
  final String titulo;

  @override
  State<_RenomearDialog> createState() => _RenomearDialogState();
}

class _RenomearDialogState extends State<_RenomearDialog> {
  late final _c = TextEditingController(text: widget.inicial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _ok() {
    final v = _c.text.trim();
    if (v.isNotEmpty) Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.titulo),
      content: TextField(
        controller: _c,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _ok(),
        decoration: const InputDecoration(labelText: 'Nome do documento'),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar')),
        FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _ok,
            child: const Text('Salvar')),
      ],
    );
  }
}
