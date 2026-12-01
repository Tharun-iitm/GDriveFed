import 'package:flutter/material.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../models/account.dart';
import 'dart:math';
import 'dart:typed_data';
import 'onboarding_screen.dart';
import 'upload_screen.dart';
import 'file_preview_screen.dart';
import '../services/index_service.dart';
import '../services/file_preview_service.dart';
import '../services/drive_service.dart';
import '../services/background_upload_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _auth = AuthService();
  final _filePreview = FilePreviewService();
  static final Map<String, Uint8List> _thumbCache = {};

  bool _selectionMode = false;
  final Set<String> _selectedIds = {};
  bool _bulkDeleting = false;

  bool _autoBackupEnabled = false;
  bool _autoBackupLoading = false;

  // Sort state shared by Browse and Search
  // sortBy: 'uploaded' or 'taken' — sortDesc: true = newest first
  String _sortBy = 'uploaded';
  bool _sortDesc = true;

  DriveAccount? _master;
  List<DriveAccount> _storageAccounts = [];
  bool _loading = true;
  int _currentTab = 0;
  int _uploadTabTick = 0;

  final _indexService = IndexService();
  final _driveService = DriveService();
  List<FileEntry> _files = [];
  bool _loadingFiles = false;
  String _selectedFilter = 'All';
  String _searchQuery = '';
  final _searchController = TextEditingController();
  bool _refreshingQuota = false;

  final _accountColors = const [
    Color(0xFFD97757), // Claude terracotta orange
    Color(0xFF4F9D69), // Sage green
    Color(0xFFD49B35), // Warm ochre
    Color(0xFF6B8EAE), // Slate blue
    Color(0xFF9B7EDE), // Muted violet
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAccounts().then((_) => _loadFiles());
    _loadAutoBackupState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  // Coming back to the app (e.g. after deleting stuff in Drive/Photos) re-reads real quota
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) {
      _refreshRealQuota(_storageAccounts);
    }
  }

  Future<void> _loadAutoBackupState() async {
    final enabled = await BackgroundUploadService.isAutoBackupEnabled();
    if (!mounted) return;
    setState(() => _autoBackupEnabled = enabled);
  }

  Future<void> _toggleAutoBackup(bool value) async {
    final c = context.colors;
    setState(() => _autoBackupLoading = true);
    final success = await BackgroundUploadService.setAutoBackupEnabled(value);
    if (!mounted) return;
    setState(() {
      _autoBackupLoading = false;
      if (success) {
        _autoBackupEnabled = value;
      }
    });
    if (!success && value) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Photo access permission is needed for auto-backup',
            style: TextStyle(color: c.textPrimary),
          ),
          backgroundColor: c.surface,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _loadAccounts() async {
    final master = await _auth.getMasterAccount();
    final storage = await _auth.getStorageAccounts();
    if (!mounted) return;
    setState(() {
      _master = master;
      _storageAccounts = storage;
      _loading = false;
    });

    // Refresh real quota in the background — don't block the first paint
    _refreshRealQuota(storage);
  }

  Future<void> _refreshRealQuota(List<DriveAccount> accounts) async {
    if (_refreshingQuota) return;
    if (mounted) setState(() => _refreshingQuota = true);
    try {
      bool changed = false;
      for (final acc in accounts) {
        final headers = await _auth.getAuthHeaders(acc.email);
        if (headers == null) continue;
        final quota = await _driveService.getStorageQuota(headers);
        if (quota == null) continue;
        if (acc.usedBytes != quota['used'] || acc.totalBytes != quota['total']) {
          acc.usedBytes = quota['used']!;
          acc.totalBytes = quota['total']!;
          changed = true;
        }
      }
      if (changed) {
        await _auth.saveStorageAccounts(accounts);
      }
    } finally {
      if (mounted) setState(() => _refreshingQuota = false);
    }
  }

  // Refresh real storage numbers + the file list together
  Future<void> _refreshAll() async {
    await Future.wait([_refreshRealQuota(_storageAccounts), _loadFiles()]);
  }

  Future<void> _loadFiles() async {
    if (_loadingFiles) return;
    setState(() => _loadingFiles = true);
    try {
      final merged = <FileEntry>[];
      for (final acc in _storageAccounts) {
        final headers = await _auth.getAuthHeaders(acc.email);
        if (headers == null) continue;

        final files = await _driveService.listMediaFiles(headers);
        for (final f in files) {
          merged.add(FileEntry(
            id: f['id'] as String,
            name: f['name'] as String? ?? 'Untitled',
            mimeType: f['mimeType'] as String? ?? '',
            sizeBytes: int.tryParse('${f['size'] ?? 0}') ?? 0,
            uploadedAt: f['createdTime'] as String? ?? '',
            folder: '/',
            storedIn: acc.email,
            driveFileId: f['id'] as String,
            takenAt: f['takenAt'] as String?,
          ));
        }
      }
      if (!mounted) return;
      setState(() => _files = merged);
    } finally {
      if (mounted) setState(() => _loadingFiles = false);
    }
  }

  Future<void> _addStorageAccount() async {
    final account = await _auth.signInAccount();
    if (account == null) return;

    final master = await _auth.getMasterAccount();
    if (master != null && account.email == master.email) {
      _showError('That is your master account — pick a different one.');
      return;
    }
    if (_storageAccounts.any((a) => a.email == account.email)) {
      _showError('${account.email} is already added.');
      return;
    }

    final newAccount = DriveAccount(
      email: account.email,
      displayName: account.displayName,
      photoUrl: account.photoUrl,
      isMaster: false,
    );
    setState(() => _storageAccounts.add(newAccount));
    await _auth.saveStorageAccounts(_storageAccounts);
  }

  void _showError(String msg) {
    final c = context.colors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: TextStyle(color: c.textPrimary)),
        backgroundColor: c.surface,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _onSelectTab(int index) {
    final previousTab = _currentTab;
    setState(() {
      _currentTab = index;
      if (index == 2) {
        _uploadTabTick++;
      }
    });
    if (previousTab == 2 && (index == 0 || index == 1)) {
      _loadAccounts().then((_) => _loadFiles());
    }
  }

  Future<void> _confirmSignOut() async {
    final c = context.colors;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: c.border),
        ),
        title: Text('Sign out?', style: TextStyle(color: c.textPrimary)),
        content: Text(
          'This will remove all accounts from the app. Your files in Google Drive will not be deleted.',
          style: TextStyle(color: c.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Sign out', style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await _auth.signOutAll();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const OnboardingScreen()),
        (_) => false,
      );
    }
  }

  int get _totalBytes => _storageAccounts.fold(0, (sum, a) => sum + a.totalBytes);
  int get _usedBytes => _storageAccounts.fold(0, (sum, a) => sum + a.usedBytes);
  int get _freeBytes => _totalBytes - _usedBytes;

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  String _gbNum(int bytes) {
    final g = bytes / (1024 * 1024 * 1024);
    if (g >= 100 || (g - g.round()).abs() < 0.05) return g.round().toString();
    return g.toStringAsFixed(1);
  }

  String _usageText(int used, int total) {
    const gb = 1024 * 1024 * 1024;
    if (used < gb) return '${_formatBytes(used)} / ${_gbNum(total)} GB';
    return '${_gbNum(used)} / ${_gbNum(total)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (_loading) {
      return Scaffold(
        backgroundColor: c.bg,
        body: Center(child: CircularProgressIndicator(color: c.accent)),
      );
    }

    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: IndexedStack(
          index: _currentTab,
          children: [
            _buildHomeTab(),
            _buildBrowseTab(),
            UploadScreen(
              refreshTick: _uploadTabTick,
              onUploadComplete: _refreshAll,
            ),
            _buildSettingsTab(),
          ],
        ),
      ),
      bottomNavigationBar: _buildBottomNav(),
    );
  }

  Widget _buildSearchBar() {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: TextField(
        controller: _searchController,
        style: TextStyle(color: c.textPrimary, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search across all drives…',
          hintStyle: TextStyle(color: c.textDim),
          border: InputBorder.none,
          icon: Icon(Icons.search, color: c.textDim, size: 18),
          suffixIcon: _searchQuery.isEmpty
              ? null
              : GestureDetector(
                  onTap: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                  child: Icon(Icons.close, color: c.textDim, size: 18),
                ),
        ),
        onChanged: (v) => setState(() => _searchQuery = v),
      ),
    );
  }

  Widget _buildFilterChips() {
    final c = context.colors;
    final filters = ['All', 'Images', 'Videos', 'Documents'];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: filters.map((f) {
          final active = _selectedFilter == f;
          return GestureDetector(
            onTap: () => setState(() => _selectedFilter = f),
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: active ? c.accent.withOpacity(0.14) : c.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: active ? c.accent : c.border),
              ),
              child: Text(
                f,
                style: TextStyle(
                  color: active ? c.accent : c.textSecondary,
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildSortButton() {
    final c = context.colors;
    String currentLabel() {
      final field = _sortBy == 'taken' ? 'Taken' : 'Uploaded';
      final dir = _sortDesc ? 'Newest' : 'Oldest';
      return '$dir · $field';
    }

    return PopupMenuButton<String>(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: c.border),
      ),
      onSelected: (value) {
        setState(() {
          switch (value) {
            case 'uploaded_desc': _sortBy = 'uploaded'; _sortDesc = true; break;
            case 'uploaded_asc': _sortBy = 'uploaded'; _sortDesc = false; break;
            case 'taken_desc': _sortBy = 'taken'; _sortDesc = true; break;
            case 'taken_asc': _sortBy = 'taken'; _sortDesc = false; break;
          }
        });
      },
      itemBuilder: (ctx) => [
        _sortMenuItem('uploaded_desc', 'Newest uploaded'),
        _sortMenuItem('uploaded_asc', 'Oldest uploaded'),
        _sortMenuItem('taken_desc', 'Newest taken'),
        _sortMenuItem('taken_asc', 'Oldest taken'),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort, color: c.textSecondary, size: 14),
            const SizedBox(width: 6),
            Text(
              currentLabel(),
              style: TextStyle(
                color: c.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<String> _sortMenuItem(String value, String label) {
    final c = context.colors;
    final isActive = (value == 'uploaded_desc' && _sortBy == 'uploaded' && _sortDesc) ||
        (value == 'uploaded_asc' && _sortBy == 'uploaded' && !_sortDesc) ||
        (value == 'taken_desc' && _sortBy == 'taken' && _sortDesc) ||
        (value == 'taken_asc' && _sortBy == 'taken' && !_sortDesc);
    return PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(isActive ? Icons.check : null, color: c.accent, size: 16),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              color: isActive ? c.accent : c.textPrimary,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFileList(List<FileEntry> files) {
    final c = context.colors;
    var filtered = _selectedFilter == 'All'
        ? List<FileEntry>.from(files)
        : files.where((f) {
            switch (_selectedFilter) {
              case 'Images':
                return f.isImage;
              case 'Videos':
                return f.isVideo;
              case 'Documents':
                return f.isDocument;
              default:
                return true;
            }
          }).toList();

    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      filtered = filtered.where((f) => f.name.toLowerCase().contains(q)).toList();
    }

    filtered.sort((a, b) {
      final aDate = _sortBy == 'taken' ? a.takenDateTime : a.uploadedDateTime;
      final bDate = _sortBy == 'taken' ? b.takenDateTime : b.uploadedDateTime;
      final cmp = aDate.compareTo(bDate);
      return _sortDesc ? -cmp : cmp;
    });

    if (_loadingFiles) {
      return Center(child: CircularProgressIndicator(color: c.accent));
    }

    if (filtered.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_upload_outlined, color: c.textDim, size: 48),
            const SizedBox(height: 14),
            Text(
              _searchQuery.isNotEmpty ? 'No matching files' : 'No files yet',
              style: TextStyle(color: c.textSecondary, fontSize: 15),
            ),
            const SizedBox(height: 6),
            Text(
              _searchQuery.isNotEmpty
                  ? 'Try a different search'
                  : 'Upload something to see it here',
              style: TextStyle(color: c.textDim, fontSize: 13),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      itemCount: filtered.length,
      itemBuilder: (ctx, i) => _buildFileRow(filtered[i]),
    );
  }

  Widget _buildFileRow(FileEntry file) {
    final c = context.colors;
    final accountIndex = _storageAccounts.indexWhere((a) => a.email == file.storedIn);
    final color = accountIndex >= 0
        ? _accountColors[accountIndex % _accountColors.length]
        : c.accent;

    Color iconColor;
    if (file.isImage) {
      iconColor = c.accent;
    } else if (file.isVideo) {
      iconColor = const Color(0xFF4F9D69);
    } else if (file.isAudio) {
      iconColor = const Color(0xFF9B7EDE);
    } else {
      iconColor = const Color(0xFFD49B35);
    }

    final isSelected = _selectedIds.contains(file.id);

    return GestureDetector(
      onTap: () async {
        if (_selectionMode) {
          _toggleSelect(file.id);
          return;
        }
        final deleted = await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => FilePreviewScreen(file: file)),
        );
        if (deleted == true) {
          _thumbCache.remove(file.driveFileId);
          await _refreshAll();
        }
      },
      onLongPress: () {
        if (!_selectionMode) _enterSelectionMode(file.id);
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: isSelected ? c.accent.withOpacity(0.10) : c.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? c.accent.withOpacity(0.45) : c.border,
          ),
        ),
        child: Row(
          children: [
            if (_selectionMode) ...[
              Icon(
                isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                color: isSelected ? c.accent : c.textDim,
                size: 20,
              ),
              const SizedBox(width: 10),
            ],
            _buildThumbOrIcon(file, iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${_formatBytes(file.sizeBytes)} · ${file.storedIn.split('@').first}',
                    style: TextStyle(color: c.textSecondary, fontSize: 11),
                  ),
                ],
              ),
            ),
            if (!_selectionMode) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, color: c.textDim, size: 18),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildThumbOrIcon(FileEntry file, Color iconColor) {
    final c = context.colors;
    if (!file.isImage) {
      return Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: iconColor.withOpacity(0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Center(
          child: Text(
            file.extension,
            style: TextStyle(
              color: iconColor,
              fontSize: 9,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    if (_thumbCache.containsKey(file.driveFileId)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.memory(
          _thumbCache[file.driveFileId]!,
          width: 38,
          height: 38,
          fit: BoxFit.cover,
        ),
      );
    }

    return FutureBuilder<Uint8List?>(
      future: _fetchThumbnail(file),
      builder: (ctx, snap) {
        if (snap.connectionState == ConnectionState.done && snap.data != null) {
          _thumbCache[file.driveFileId] = snap.data!;
          return ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              snap.data!,
              width: 38,
              height: 38,
              fit: BoxFit.cover,
            ),
          );
        }
        return Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            child: snap.connectionState == ConnectionState.waiting
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: c.accent,
                    ),
                  )
                : Icon(Icons.image_outlined, color: iconColor, size: 16),
          ),
        );
      },
    );
  }

  Future<Uint8List?> _fetchThumbnail(FileEntry file) async {
    final headers = await _auth.getAuthHeaders(file.storedIn);
    if (headers == null) return null;
    return await _filePreview.getThumbnail(file.driveFileId, headers);
  }

  Widget _buildHomeTab() {
    final c = context.colors;
    return RefreshIndicator(
      color: c.accent,
      backgroundColor: c.surface,
      onRefresh: _refreshAll,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(),
            const SizedBox(height: 28),
            _buildStorageRing(),
            const SizedBox(height: 28),
            _buildSectionLabel('Storage accounts'),
            const SizedBox(height: 10),
            ..._storageAccounts.asMap().entries.map((e) => _buildAccountRow(e.value, e.key)),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final c = context.colors;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Storage',
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${_storageAccounts.length} accounts · ${_formatBytes(_freeBytes)} free',
                style: TextStyle(color: c.textSecondary, fontSize: 13),
              ),
            ],
          ),
        ),
        GestureDetector(
          onTap: _refreshingQuota ? null : _refreshAll,
          child: _refreshingQuota
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                )
              : Icon(Icons.refresh, color: c.textSecondary, size: 20),
        ),
        const SizedBox(width: 14),
        AccountAvatar(
          photoUrl: _master?.photoUrl,
          fallbackText: AccountAvatar.initial(_master?.displayName),
          size: 38,
          gradientFallback: true,
        ),
      ],
    );
  }

  Widget _buildStorageRing() {
    final c = context.colors;
    final usedFraction = _totalBytes > 0 ? _usedBytes / _totalBytes : 0.0;
    return Center(
      child: Column(
        children: [
          SizedBox(
            width: 160,
            height: 160,
            child: CustomPaint(
              painter: _RingPainter(
                used: usedFraction,
                trackColor: c.surfaceAlt,
                colors: _accountColors,
                accounts: _storageAccounts,
              ),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 104,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _usageText(_usedBytes, _totalBytes),
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'used',
                      style: TextStyle(color: c.textSecondary, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 16,
            runSpacing: 6,
            children: _storageAccounts.asMap().entries.map((e) {
              final color = _accountColors[e.key % _accountColors.length];
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _formatBytes(e.value.usedBytes),
                    style: TextStyle(color: c.textSecondary, fontSize: 11),
                  ),
                ],
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountRow(DriveAccount account, int index) {
    final c = context.colors;
    final color = _accountColors[index % _accountColors.length];
    final usageFraction = account.totalBytes > 0 ? account.usedBytes / account.totalBytes : 0.0;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          AccountAvatar(
            photoUrl: account.photoUrl,
            fallbackText: 'A${index + 1}',
            size: 36,
            ringColor: color,
            fallbackColor: color,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account.email,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: usageFraction,
                          backgroundColor: c.surfaceAlt,
                          valueColor: AlwaysStoppedAnimation<Color>(color),
                          minHeight: 3,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _usageText(account.usedBytes, account.totalBytes),
                      style: TextStyle(color: c.textSecondary, fontSize: 10),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _toggleSelect(String fileId) {
    setState(() {
      if (_selectedIds.contains(fileId)) {
        _selectedIds.remove(fileId);
        if (_selectedIds.isEmpty) _selectionMode = false;
      } else {
        _selectedIds.add(fileId);
      }
    });
  }

  void _enterSelectionMode(String fileId) {
    setState(() {
      _selectionMode = true;
      _selectedIds.add(fileId);
    });
  }

  void _cancelSelection() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  Future<void> _bulkDelete() async {
    final c = context.colors;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: c.border),
        ),
        title: Text(
          'Delete ${_selectedIds.length} files?',
          style: TextStyle(color: c.textPrimary),
        ),
        content: Text(
          'These files will be permanently deleted from their Google Drives. This cannot be undone.',
          style: TextStyle(color: c.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete', style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _bulkDeleting = true);
    final selectedFiles = _files.where((f) => _selectedIds.contains(f.id)).toList();

    final byAccount = <String, List<FileEntry>>{};
    for (final f in selectedFiles) {
      byAccount.putIfAbsent(f.storedIn, () => []).add(f);
    }

    for (final entry in byAccount.entries) {
      final headers = await _auth.getAuthHeaders(entry.key);
      if (headers == null) continue;
      for (final f in entry.value) {
        await _driveService.deleteFile(f.driveFileId, headers);
      }
    }

    final master = await _auth.getMasterAccount();
    if (master != null) {
      final masterHeaders = await _auth.getAuthHeaders(master.email);
      if (masterHeaders != null) {
        await _indexService.removeFileEntries(
          masterHeaders: masterHeaders,
          fileEntryIds: _selectedIds,
        );
      }
    }

    for (final f in selectedFiles) {
      _thumbCache.remove(f.driveFileId);
    }

    if (!mounted) return;
    setState(() {
      _bulkDeleting = false;
      _selectionMode = false;
      _selectedIds.clear();
    });
    await _refreshAll();
  }

  Widget _buildBrowseTab() {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          child: _selectionMode
              ? Row(
                  children: [
                    GestureDetector(
                      onTap: _cancelSelection,
                      child: Icon(Icons.close, color: c.textSecondary, size: 22),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      '${_selectedIds.length} selected',
                      style: TextStyle(
                        color: c.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: _bulkDeleting ? null : _bulkDelete,
                      child: _bulkDeleting
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.danger,
                              ),
                            )
                          : Icon(Icons.delete_outline, color: c.danger, size: 24),
                    ),
                  ],
                )
              : Row(
                  children: [
                    Text(
                      'All Files',
                      style: TextStyle(
                        color: c.textPrimary,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const Spacer(),
                    _buildSortButton(),
                    const SizedBox(width: 14),
                    if (_loadingFiles)
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.accent,
                        ),
                      )
                    else
                      GestureDetector(
                        onTap: _refreshAll,
                        child: Icon(Icons.refresh, color: c.textSecondary, size: 20),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: _buildSearchBar(),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: _buildFilterChips(),
        ),
        const SizedBox(height: 14),
        Expanded(child: _buildFileList(_files)),
      ],
    );
  }

  Widget _buildBottomNav() {
    final c = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.border, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: _navItem(
                  Icons.home_outlined,
                  Icons.home_rounded,
                  'Home',
                  0,
                ),
              ),
              Expanded(
                child: _navItem(
                  Icons.folder_outlined,
                  Icons.folder_rounded,
                  'Browse',
                  1,
                ),
              ),
              Expanded(
                child: _navItem(
                  Icons.cloud_upload_outlined,
                  Icons.cloud_upload_rounded,
                  'Upload',
                  2,
                ),
              ),
              Expanded(
                child: _navItem(
                  Icons.settings_outlined,
                  Icons.settings_rounded,
                  'Settings',
                  3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem(IconData icon, IconData activeIcon, String label, int index) {
    final c = context.colors;
    final active = _currentTab == index;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _onSelectTab(index),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
              color: active ? c.accent.withOpacity(0.14) : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              active ? activeIcon : icon,
              color: active ? c.accent : c.textSecondary,
              size: 21,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: TextStyle(
              color: active ? c.accent : c.textSecondary,
              fontSize: 11,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

Widget _buildSettingsTab() {
    final c = context.colors;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Settings',
            style: TextStyle(
              color: c.textPrimary,
              fontSize: 24,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 20),
          _buildSectionLabel('Appearance'),
          const SizedBox(height: 10),
          _buildThemeSelectorCard(),
          const SizedBox(height: 24),
          _buildSectionLabel('Backup'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: c.accent.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.cloud_sync_outlined, color: c.accent, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Auto-backup photos & videos',
                        style: TextStyle(
                          color: c.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _autoBackupEnabled
                            ? 'Watching your camera roll — new items upload automatically'
                            : 'Off — upload manually from the Upload tab',
                        style: TextStyle(color: c.textSecondary, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                _autoBackupLoading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.accent,
                        ),
                      )
                    : Switch(
                        value: _autoBackupEnabled,
                        activeThumbColor: Colors.white,
                        activeTrackColor: c.accent,
                        onChanged: _toggleAutoBackup,
                      ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          _buildSectionLabel('Master account'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border),
            ),
            child: Row(
              children: [
                AccountAvatar(
                  photoUrl: _master?.photoUrl,
                  fallbackText: AccountAvatar.initial(_master?.displayName),
                  size: 38,
                  gradientFallback: true,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _master?.displayName ?? '',
                        style: TextStyle(
                          color: c.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        _master?.email ?? '',
                        style: TextStyle(color: c.textSecondary, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.verified_user_outlined, color: c.accent, size: 18),
              ],
            ),
          ),
          const SizedBox(height: 24),
          _buildSectionLabel('Storage accounts'),
          const SizedBox(height: 10),
          ..._storageAccounts.asMap().entries.map((e) {
            final color = _accountColors[e.key % _accountColors.length];
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.border),
              ),
              child: Row(
                children: [
                  AccountAvatar(
                    photoUrl: e.value.photoUrl,
                    fallbackText: 'A${e.key + 1}',
                    size: 34,
                    ringColor: color,
                    fallbackColor: color,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      e.value.email,
                      style: TextStyle(color: c.textPrimary, fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${_formatBytes(e.value.freeBytes)} free',
                    style: TextStyle(color: c.textSecondary, fontSize: 11),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: _addStorageAccount,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.border),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add, color: c.accent, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    'Add storage account',
                    style: TextStyle(
                      color: c.accent,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          _buildSectionLabel('Danger zone'),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: _confirmSignOut,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: c.dangerSurface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.dangerBorder),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.logout, color: c.danger, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    'Sign out all accounts',
                    style: TextStyle(
                      color: c.danger,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 28),
          Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => openExternalUrl(context, kPrivacyPolicyUrl),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    child: Text(
                      'Privacy Policy',
                      style: TextStyle(
                        color: c.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.underline,
                        decorationColor: c.textDim,
                      ),
                    ),
                  ),
                ),
                Text('·', style: TextStyle(color: c.textDim, fontSize: 14)),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => openExternalUrl(context, kTermsOfServiceUrl),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    child: Text(
                      'Terms of Service',
                      style: TextStyle(
                        color: c.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.underline,
                        decorationColor: c.textDim,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildThemeSelectorCard() {
    final c = context.colors;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeMode,
      builder: (context, currentMode, _) {
        String description;
        switch (currentMode) {
          case ThemeMode.system:
            description = 'Automatically matches your device appearance';
            break;
          case ThemeMode.light:
            description = 'Light theme with pure white background';
            break;
          case ThemeMode.dark:
            description = 'Dark theme with deep black background';
            break;
        }

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: c.accent.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      currentMode == ThemeMode.light
                          ? Icons.light_mode_outlined
                          : currentMode == ThemeMode.dark
                              ? Icons.dark_mode_outlined
                              : Icons.brightness_auto_outlined,
                      color: c.accent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Theme',
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: TextStyle(color: c.textSecondary, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: c.surfaceAlt,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    _themeOption(
                      label: 'System',
                      icon: Icons.brightness_auto_outlined,
                      mode: ThemeMode.system,
                      selected: currentMode == ThemeMode.system,
                    ),
                    _themeOption(
                      label: 'Light',
                      icon: Icons.light_mode_outlined,
                      mode: ThemeMode.light,
                      selected: currentMode == ThemeMode.light,
                    ),
                    _themeOption(
                      label: 'Dark',
                      icon: Icons.dark_mode_outlined,
                      mode: ThemeMode.dark,
                      selected: currentMode == ThemeMode.dark,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _themeOption({
    required String label,
    required IconData icon,
    required ThemeMode mode,
    required bool selected,
  }) {
    final c = context.colors;
    return Expanded(
      child: GestureDetector(
        onTap: () => appThemeMode.value = mode,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? c.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected ? Colors.white : c.textSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.white : c.textSecondary,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionLabel(String label) {
    final c = context.colors;
    return Text(
      label.toUpperCase(),
      style: TextStyle(
        color: c.textDim,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.9,
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double used;
  final Color trackColor;
  final List<Color> colors;
  final List<DriveAccount> accounts;

  _RingPainter({
    required this.used,
    required this.trackColor,
    required this.colors,
    required this.accounts,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 12;
    const strokeWidth = 12.0;
    const startAngle = -pi / 2;
    const fullCircle = 2 * pi;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    final total = accounts.fold(0, (sum, a) => sum + a.totalBytes);
    if (total == 0) return;

    double currentAngle = startAngle;
    for (int i = 0; i < accounts.length; i++) {
      final fraction = accounts[i].usedBytes / total;
      if (fraction <= 0) continue;
      final sweep = fullCircle * fraction;
      final paint = Paint()
        ..color = colors[i % colors.length]
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        currentAngle,
        sweep,
        false,
        paint,
      );
      currentAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => true;
}

class AccountAvatar extends StatelessWidget {
  final String? photoUrl;
  final String fallbackText;
  final double size;
  final Color? ringColor;
  final Color fallbackColor;
  final bool gradientFallback;

  const AccountAvatar({
    super.key,
    required this.photoUrl,
    required this.fallbackText,
    this.size = 36,
    this.ringColor,
    this.fallbackColor = const Color(0xFFD97757),
    this.gradientFallback = false,
  });

  static String initial(String? name) =>
      (name == null || name.isEmpty) ? 'U' : name.substring(0, 1).toUpperCase();

  @override
  Widget build(BuildContext context) {
    final inner = ringColor != null ? size - 4 : size;

    final fallback = Container(
      width: inner,
      height: inner,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: gradientFallback ? null : fallbackColor.withOpacity(0.15),
        gradient: gradientFallback
            ? const LinearGradient(
                colors: [Color(0xFFD97757), Color(0xFFC46243)],
              )
            : null,
      ),
      child: Center(
        child: Text(
          fallbackText,
          style: TextStyle(
            color: gradientFallback ? Colors.white : fallbackColor,
            fontSize: inner * 0.36,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );

    final url = photoUrl;
    final Widget content = (url == null || url.isEmpty)
        ? fallback
        : ClipOval(
            child: Image.network(
              url,
              width: inner,
              height: inner,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => fallback,
              loadingBuilder: (ctx, child, progress) =>
                  progress == null ? child : fallback,
            ),
          );

    if (ringColor == null) return content;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ringColor!, width: 2),
      ),
      child: Center(child: content),
    );
  }
}