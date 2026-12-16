// ignore_for_file: deprecated_member_use
// TODO(migration) : package:flutter/material.dart est déprécié depuis Flutter 3.47 au profit de package:material_ui/material_ui.dart ; migration à faire et à tester avec le SDK (cf. docs/DECISIONS.md, D-078).
import 'dart:async';
import 'package:flutter/material.dart';
import '../sync/api_client.dart';
import '../sync/local_db.dart';
import '../sync/sync_engine.dart';

class CivitasApp extends StatelessWidget {
  const CivitasApp({super.key, required this.api, required this.engineFactory});
  final ApiClient api; final Future<SyncEngine> Function() engineFactory;
  @override
  Widget build(BuildContext context) => MaterialApp(
      title: 'CIVITAS-GABON', theme: ThemeData(colorSchemeSeed: const Color(0xFF0B6B3A), useMaterial3: true),
      home: LoginScreen(api: api, engineFactory: engineFactory));
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.api, required this.engineFactory});
  final ApiClient api; final Future<SyncEngine> Function() engineFactory;
  @override State<LoginScreen> createState() => _LoginState();
}

class _LoginState extends State<LoginScreen> {
  final _email = TextEditingController(), _pw = TextEditingController(), _totp = TextEditingController();
  String? _error; bool _busy = false;

  Future<void> _go() async {
    setState(() { _busy = true; _error = null; });
    try {
      await widget.api.login(_email.text.trim(), _pw.text, _totp.text.trim());
      final engine = await widget.engineFactory();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => DraftsScreen(engine: engine)));
    } on NetworkUnavailable {
      setState(() => _error = 'Connexion impossible. Vérifiez votre réseau : la première connexion exige Internet.');
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Connexion')),
      body: Padding(padding: const EdgeInsets.all(24), child: ListView(children: [
        TextField(controller: _email, decoration: const InputDecoration(labelText: 'Adresse e-mail'), keyboardType: TextInputType.emailAddress),
        TextField(controller: _pw, decoration: const InputDecoration(labelText: 'Mot de passe'), obscureText: true),
        TextField(controller: _totp, decoration: const InputDecoration(labelText: 'Code à 6 chiffres (application d\'authentification)'), keyboardType: TextInputType.number, maxLength: 6),
        if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _go, child: Text(_busy ? 'Connexion…' : 'Se connecter')),
      ])));
}

class DraftsScreen extends StatefulWidget {
  const DraftsScreen({super.key, required this.engine});
  final SyncEngine engine;
  @override State<DraftsScreen> createState() => _DraftsState();
}

class _DraftsState extends State<DraftsScreen> {
  Timer? _timer;
  @override void initState() { super.initState(); widget.engine.syncOnce(); _timer = Timer.periodic(const Duration(seconds: 30), (_) => widget.engine.syncOnce()); }
  @override void dispose() { _timer?.cancel(); super.dispose(); }

  String _banner(SyncState s) {
    final n = s.pending;
    return switch (s.link) {
      Link.online => n == 0 ? 'Connecté — tout est synchronisé' : 'Connecté — $n en attente d\'envoi',
      Link.offline => 'Hors connexion — $n opération(s) en attente (envoi automatique au retour du réseau)',
      Link.authRequired => 'Session expirée — reconnectez-vous pour envoyer vos dossiers',
    };
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Mes dossiers de naissance'), actions: [IconButton(icon: const Icon(Icons.sync), tooltip: 'Synchroniser', onPressed: widget.engine.syncOnce)]),
      body: ValueListenableBuilder<SyncState>(valueListenable: widget.engine.state, builder: (_, s, __) {
        final drafts = widget.engine.db.drafts();
        return Column(children: [
          Container(width: double.infinity, color: s.link == Link.online ? Colors.green.shade100 : Colors.orange.shade100, padding: const EdgeInsets.all(8), child: Text(_banner(s))),
          if (s.blocked > 0) Container(width: double.infinity, color: Colors.red.shade100, padding: const EdgeInsets.all(8),
              child: Text('${s.blocked} opération(s) refusée(s) ou en conflit : voir votre responsable.')),
          Expanded(child: drafts.isEmpty ? const Center(child: Text('Aucun dossier. Appuyez sur + pour commencer.'))
              : ListView(children: drafts.map((d) => _tile(context, d)).toList())),
        ]);
      }),
      floatingActionButton: FloatingActionButton.extended(icon: const Icon(Icons.add), label: const Text('Nouvelle déclaration'),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DraftFormScreen(engine: widget.engine)))));

  Widget _tile(BuildContext context, Draft d) {
    final c = d.content; final name = '${(c['child'] as Map?)?['last_name'] ?? ''} ${(c['child'] as Map?)?['first_name'] ?? ''}'.trim();
    final label = switch (d.status) { 'DRAFT' => 'Brouillon', 'SUBMITTED' => 'Soumis', 'UNDER_REVIEW' => 'En instruction', 'INCOMPLETE' => 'Complément demandé',
      'APPROVED' => 'Validé', 'REGISTERED' => 'Inscrit', 'REJECTED' => 'Rejeté', _ => d.status };
    return ListTile(
        title: Text(name.isEmpty ? 'Sans nom' : name), subtitle: Text('${d.reference ?? 'N° attribué à la synchronisation'} · $label${d.dirty ? ' · non envoyé' : ''}${d.flag != null ? ' · À VÉRIFIER' : ''}'),
        trailing: (d.status == 'DRAFT' || d.status == 'INCOMPLETE') && d.flag == null
            ? TextButton(onPressed: () async { await widget.engine.submit(d.entityId); widget.engine.syncOnce(); }, child: const Text('Soumettre')) : null);
  }
}

class DraftFormScreen extends StatefulWidget {
  const DraftFormScreen({super.key, required this.engine});
  final SyncEngine engine;
  @override State<DraftFormScreen> createState() => _FormState();
}

class _FormState extends State<DraftFormScreen> {
  final _k = GlobalKey<FormState>();
  final _v = <String, String>{}; String _sex = 'F'; DateTime? _birth;
  Widget _f(String key, String label, {bool req = true, TextInputType? type}) => TextFormField(
      decoration: InputDecoration(labelText: label), keyboardType: type, textCapitalization: TextCapitalization.words,
      validator: (x) => req && (x == null || x.trim().isEmpty) ? 'Ce champ est obligatoire' : null, onSaved: (x) => _v[key] = (x ?? '').trim());

  Future<void> _save() async {
    if (!_k.currentState!.validate()) return;
    if (_birth == null) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Indiquez la date de naissance.'))); return; }
    _k.currentState!.save();
    final content = <String, dynamic>{
      'child': {'first_name': _v['cf'], 'last_name': _v['cl'], 'sex': _sex, 'birth_place': _v['bp']},
      'mother': {'first_name': _v['mf'], 'last_name': _v['ml']},
      'declarant': {'first_name': _v['df'], 'last_name': _v['dl'], 'relation': _v['dr'], if ((_v['dp'] ?? '').isNotEmpty) 'phone': _v['dp']},
    };
    await widget.engine.createDraft(content: content, birthDate: _birth!.toIso8601String().substring(0, 10));
    widget.engine.syncOnce();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Nouvelle déclaration')),
      body: Form(key: _k, child: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('L\'enfant', style: TextStyle(fontWeight: FontWeight.bold)),
        _f('cl', 'Nom'), _f('cf', 'Prénom(s)'), _f('bp', 'Lieu de naissance'),
        DropdownButtonFormField<String>(initialValue: _sex, decoration: const InputDecoration(labelText: 'Sexe'),
            items: const [DropdownMenuItem(value: 'F', child: Text('Féminin')), DropdownMenuItem(value: 'M', child: Text('Masculin'))], onChanged: (x) => _sex = x ?? 'F'),
        ListTile(title: Text(_birth == null ? 'Date de naissance : à choisir' : 'Date de naissance : ${_birth!.toIso8601String().substring(0, 10)}'), trailing: const Icon(Icons.calendar_today),
            onTap: () async { final d = await showDatePicker(context: context, firstDate: DateTime(2000), lastDate: DateTime.now(), initialDate: DateTime.now()); if (d != null) setState(() => _birth = d); }),
        const SizedBox(height: 12), const Text('La mère', style: TextStyle(fontWeight: FontWeight.bold)), _f('ml', 'Nom'), _f('mf', 'Prénom(s)'),
        const SizedBox(height: 12), const Text('La personne qui déclare', style: TextStyle(fontWeight: FontWeight.bold)),
        _f('dl', 'Nom'), _f('df', 'Prénom(s)'), _f('dr', 'Lien avec l\'enfant (ex. mère, père)'), _f('dp', 'Téléphone (facultatif)', req: false, type: TextInputType.phone),
        const SizedBox(height: 20),
        FilledButton(onPressed: _save, child: const Text('Enregistrer (fonctionne sans Internet)')),
        const SizedBox(height: 8), const Text('Le dossier est conservé sur l\'appareil, chiffré, et envoyé automatiquement dès que le réseau revient. Il ne devient un acte qu\'après validation par un officier d\'état civil.', style: TextStyle(fontSize: 12)),
      ])));
}
