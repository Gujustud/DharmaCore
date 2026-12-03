import 'package:flutter/material.dart';
import 'package:pocketbase/pocketbase.dart';

import 'app_sections.dart';
import 'auth_service.dart';
import 'drawer_behavior.dart';
import 'pocketbase_service.dart';
import 'workspace_layout.dart';
import 'workspace_scaffold.dart';

/// Admin-only user list + section visibility editor.
class UsersAdminScreen extends StatefulWidget {
  const UsersAdminScreen({super.key});

  @override
  State<UsersAdminScreen> createState() => _UsersAdminScreenState();
}

class _UsersAdminScreenState extends State<UsersAdminScreen>
    with AutoOpenDrawerMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  @override
  GlobalKey<ScaffoldState> get scaffoldKey => _scaffoldKey;

  List<RecordModel> _users = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await PocketBaseService().listUsers();
      if (!mounted) return;
      setState(() {
        _users = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _openEditor({RecordModel? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _UserEditorDialog(existing: existing),
    );
    if (saved == true) await _load();
  }

  Future<void> _deleteUser(RecordModel user) async {
    final email = user.getStringValue('email');
    final id = user.id;
    if (id == AuthService.instance.userId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You cannot delete your own account.')),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete user?'),
        content: Text('Remove $email? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await PocketBaseService().deleteUserAccount(id);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: $e'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService.instance.isAdmin) {
      return WorkspaceScaffold(
        scaffoldKey: _scaffoldKey,
        appBar: AppBar(
          title: const Text('Users'),
          leading: workspaceMenuLeading(context),
        ),
        body: const Center(child: Text('Admin access required.')),
      );
    }

    return WorkspaceScaffold(
      scaffoldKey: _scaffoldKey,
      appBar: AppBar(
        title: const Text('Users'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        leading: workspaceMenuLeading(context),
        actions: [
          IconButton(
            tooltip: 'Add user',
            icon: const Icon(Icons.person_add),
            onPressed: () => _openEditor(),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        const Text(
                          'If this is a 403, set is_admin = true on your user '
                          'in PocketBase Admin, then sign out and back in.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _users.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final u = _users[i];
                      final email = u.getStringValue('email').trim();
                      final name = u.getStringValue('name').trim();
                      final role = u.getStringValue('role');
                      final isAdmin = u.data['is_admin'] == true;
                      // PB hides email unless emailVisibility — fall back to name/id.
                      final title = email.isNotEmpty
                          ? email
                          : (name.isNotEmpty ? name : u.id);
                      final subtitle = [
                        if (email.isNotEmpty && name.isNotEmpty) name,
                        if (email.isEmpty && name.isEmpty) 'email hidden',
                        if (role.isNotEmpty) role,
                        if (isAdmin) 'admin',
                      ].join(' · ');
                      return Card(
                        child: ListTile(
                          leading: Icon(
                            isAdmin ? Icons.shield : Icons.person_outline,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          title: Text(title),
                          subtitle: subtitle.isEmpty ? null : Text(subtitle),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Edit',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _openEditor(existing: u),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _deleteUser(u),
                              ),
                            ],
                          ),
                          onTap: () => _openEditor(existing: u),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

class _UserEditorDialog extends StatefulWidget {
  const _UserEditorDialog({this.existing});

  final RecordModel? existing;

  @override
  State<_UserEditorDialog> createState() => _UserEditorDialogState();
}

class _UserEditorDialogState extends State<_UserEditorDialog> {
  final _emailCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  String _role = 'full';
  bool _wikiOwner = false;
  bool _wikiReadonly = false;
  bool _isAdmin = false;
  bool _saving = false;
  late final Map<AppSection, bool> _sections;

  bool get _isNew => widget.existing == null;

  @override
  void initState() {
    super.initState();
    _sections = {
      for (final s in AppSection.values) s: true,
    };
    final u = widget.existing;
    if (u != null) {
      _emailCtrl.text = u.getStringValue('email');
      _nameCtrl.text = u.getStringValue('name');
      final role = u.getStringValue('role');
      _role = role.isEmpty ? 'full' : role;
      _wikiOwner = u.data['wiki_owner'] == true;
      _wikiReadonly = u.data['wiki_readonly'] == true;
      _isAdmin = u.data['is_admin'] == true;
      final configured = u.data['nav_sections_configured'] == true;
      for (final s in AppSection.values) {
        if (!configured) {
          _sections[s] =
              !(s == AppSection.quotes && _role == 'jobs_only');
          continue;
        }
        final v = u.data[s.fieldName];
        _sections[s] = v != false;
      }
    }
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _nameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (_isNew && (email.isEmpty || password.length < 8)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Email and password (8+ chars) are required.'),
        ),
      );
      return;
    }
    if (!_isNew && password.isNotEmpty && password.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password must be at least 8 characters.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final flags = {
        for (final e in _sections.entries) e.key.fieldName: e.value,
        // Mark that show_* checkboxes are intentional (not PB bool defaults).
        'nav_sections_configured': true,
      };
      // Keep legacy role in sync with quotes checkbox for older guards/rules.
      final role = (_sections[AppSection.quotes] == false) ? 'jobs_only' : 'full';

      if (_isNew) {
        await PocketBaseService().createUserAccount(
          email: email,
          password: password,
          name: _nameCtrl.text,
          role: role,
          wikiOwner: _wikiOwner,
          wikiReadonly: _wikiReadonly,
          sectionFlags: flags,
        );
      } else {
        await PocketBaseService().updateUserAccount(
          userId: widget.existing!.id,
          email: email.isEmpty ? null : email,
          name: _nameCtrl.text,
          role: role,
          password: password.isEmpty ? null : password,
          wikiOwner: _wikiOwner,
          wikiReadonly: _wikiReadonly,
          isAdmin: _isAdmin,
          sectionFlags: flags,
        );
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: $e'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isNew ? 'Add user' : 'Edit user'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _emailCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  border: OutlineInputBorder(),
                ),
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passwordCtrl,
                enabled: !_saving,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: _isNew ? 'Password' : 'New password (optional)',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Admin (Users settings)'),
                value: _isAdmin,
                onChanged: _saving || _isNew
                    ? null
                    : (v) => setState(() => _isAdmin = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
              ),
              if (_isNew)
                Text(
                  'New users are never admin. Promote later if needed.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Wiki owner'),
                value: _wikiOwner,
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _wikiOwner = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Wiki read-only'),
                value: _wikiReadonly,
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _wikiReadonly = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
              ),
              const SizedBox(height: 8),
              Text(
                'Sections',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              ...AppSection.values.map(
                (s) => CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(s.label),
                  value: _sections[s] ?? true,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _sections[s] = v ?? true),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}
