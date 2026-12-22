import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

const api = String.fromEnvironment('API_URL', defaultValue: 'http://127.0.0.1:8000');
typedef Json = Map<String, dynamic>;

void main() => runApp(const FarmApp());

class FarmApp extends StatelessWidget {
  const FarmApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'iFarm',
    theme: ThemeData(colorSchemeSeed: const Color(0xff126248)),
    home: BlocProvider(create: (_) => FarmCubit(http.Client()), child: const FarmScreen()),
  );
}

class ViewState {
  final Json? data;
  final bool busy;
  final String? message;
  const ViewState({this.data, this.busy = false, this.message});
}

class FarmCubit extends Cubit<ViewState> {
  FarmCubit(this.client) : super(const ViewState());
  final http.Client client;
  String _pass = '';
  Json? _pending;
  String? _lot;

  bool get hasPending => _pending != null;

  Future<void> login(String email, String password) async {
    if (state.busy) return;
    emit(const ViewState(busy: true));
    try {
      final response = await client.post(Uri.parse('$api/v1/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email.trim(), 'password': password}),
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) throw const FormatException();
      if (isClosed) return;
      final token = (jsonDecode(response.body) as Json)['token'] as String;
      emit(const ViewState());
      await load(pass: token);
    } catch (_) {
      if (!isClosed) emit(const ViewState(message: 'Sign-in failed. Check your credentials and connection.'));
    }
  }

  Future<void> switchTo(String id) async {
    if (state.busy || hasPending) return;
    emit(const ViewState(busy: true));
    try {
      final response = await client.post(Uri.parse('$api/v1/account/switch'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $_pass'},
        body: jsonEncode({'workspace': id}),
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) throw const FormatException();
      if (isClosed) return;
      emit(const ViewState());
      await load();
    } catch (_) {
      _pass = '';
      if (!isClosed) emit(const ViewState(message: 'Workspace unavailable. Sign in again.'));
    }
  }

  Future<void> logout() async {
    if (state.busy) return;
    final oldPass = _pass;
    _pass = '';
    _pending = null;
    _lot = null;
    emit(const ViewState(busy: true));
    var revoked = false;
    try {
      final response = await client.post(Uri.parse('$api/v1/auth/logout'),
        headers: {'Authorization': 'Bearer $oldPass'},
      ).timeout(const Duration(seconds: 12));
      revoked = response.statusCode == 200 || response.statusCode == 401;
    } catch (_) {
      revoked = false;
    }
    if (!isClosed) emit(ViewState(message: revoked ? null : 'Signed out locally. Server revocation unconfirmed.'));
  }

  Future<void> load({String? pass, String? lot, int? amount}) async {
    if (state.busy) return;
    if (pass != null) _pass = pass.trim();
    if (lot != null && _pending == null) {
      _lot = lot;
      _pending = {
        'request_id': const Uuid().v4(),
        'kind': 'production',
        'amount': amount,
        'occurred': DateTime.now().toUtc().toIso8601String(),
      };
    }
    emit(ViewState(data: state.data, busy: true));
    final headers = {'Authorization': 'Bearer $_pass', 'Content-Type': 'application/json'};
    try {
      if (_pending != null) {
        final result = await client.post(Uri.parse('$api/v1/lots/$_lot/events'),
          headers: headers, body: jsonEncode(_pending)).timeout(const Duration(seconds: 12));
        if (result.statusCode >= 400 && result.statusCode < 500) {
          _pending = null;
          throw const FormatException();
        }
        if (result.statusCode != 200) throw const FormatException();
        _pending = null;
      }
      final result = await client.get(Uri.parse('$api/v1/workspace'),
        headers: headers).timeout(const Duration(seconds: 12));
      if (result.statusCode != 200) throw const FormatException();
      if (!isClosed) emit(ViewState(data: jsonDecode(utf8.decode(result.bodyBytes)) as Json));
    } catch (_) {
      if (!isClosed) {
        emit(ViewState(data: state.data, message: hasPending
          ? 'Delivery unknown. Retry the same entry before closing.'
          : 'Check your pass and connection. Refresh balances before entering more stock.'));
      }
    }
  }

  @override
  Future<void> close() {
    client.close();
    return super.close();
  }
}

class FarmScreen extends StatefulWidget {
  const FarmScreen({super.key});
  @override
  State<FarmScreen> createState() => _FarmScreenState();
}

class _FarmScreenState extends State<FarmScreen> {
  final secret = TextEditingController();
  final email = TextEditingController();
  bool demo = false;

  @override
  void dispose() {
    email.dispose();
    secret.dispose();
    super.dispose();
  }

  Future<void> add(FarmCubit cubit, Json lot) async {
    final amount = await showDialog<int>(context: context, builder: (ctx) {
      String input = '';
      return AlertDialog(
        title: Text('Add production · ${lot["unit"]}'),
        content: TextField(keyboardType: TextInputType.number,
          onChanged: (value) => input = value),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () {
            final n = int.tryParse(input);
            if (n != null && n > 0) Navigator.pop(ctx, n);
          }, child: const Text('Save')),
        ],
      );
    });
    if (mounted && amount != null) await cubit.load(lot: lot['id'] as String, amount: amount);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<FarmCubit>();
    final state = context.watch<FarmCubit>().state;
    final data = state.data;
    final profile = data?['profile'] as Json?;
    return Scaffold(
      appBar: AppBar(title: const Text('iFarm · Lesotho'), actions: [
        if (data != null) TextButton(onPressed: state.busy || cubit.hasPending ? null : cubit.logout,
          child: const Text('Sign out')),
      ]),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('TRAINING WORKSPACE'),
        if (state.busy) const LinearProgressIndicator(),
        if (state.message != null) Text(state.message!),
        if (data == null) ...[
          if (!demo) TextField(controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email')),
          TextField(controller: secret, obscureText: true,
            decoration: InputDecoration(labelText: demo ? 'Demo pass' : 'Password')),
          FilledButton(onPressed: state.busy ? null : () {
            if (demo) {
              cubit.load(pass: secret.text);
            } else {
              cubit.login(email.text, secret.text);
            }
            email.clear();
            secret.clear();
          }, child: const Text('Continue')),
          TextButton(onPressed: state.busy ? null : () {
            secret.clear();
            setState(() => demo = !demo);
          }, child: Text(demo ? 'Use email' : 'Use demo pass')),
          const Text('Register or recover your account in the web portal.'),
        ] else ...[
          if (profile != null)
            for (final w in (profile['workspaces'] as List).cast<Json>())
              if (w['id'] != profile['current'])
                TextButton(onPressed: state.busy || cubit.hasPending ? null :
                  () => cubit.switchTo(w['id'] as String),
                  child: Text('Switch to ${w["name"]}')),
          Text(data['name'] as String, style: Theme.of(context).textTheme.headlineMedium),
          OutlinedButton(onPressed: state.busy ? null : () => cubit.load(),
            child: Text(cubit.hasPending ? 'Retry entry' : 'Refresh')),
          for (final lot in (data['lots'] as List).cast<Json>())
            Card(child: ListTile(
              title: Text('${lot["batch"]} · ${lot["product"]}'),
              subtitle: Text('${lot["free"]} free · ${lot["reserved"]} reserved'),
              trailing: IconButton(tooltip: 'Record production', icon: const Icon(Icons.add),
                onPressed: state.busy || state.message != null || lot['production_status'] != null ? null : () => add(cubit, lot)),
            )),
          const Text('Orders'),
          for (final order in (data['orders'] as List).cast<Json>())
            ListTile(title: Text('${order["product"]} · ${order["packs"]} packs'),
              subtitle: Text(order['state'] as String)),
        ],
      ]),
    );
  }
}
