class DriveAccount {
  final String email;
  final String displayName;
  final String photoUrl;
  final bool isMaster;
  int usedBytes;
  int totalBytes;

  DriveAccount({
    required this.email,
    required this.displayName,
    required this.photoUrl,
    required this.isMaster,
    this.usedBytes = 0,
    this.totalBytes = 15 * 1024 * 1024 * 1024, // 15 GB default
  });

  int get freeBytes => totalBytes - usedBytes;

  double get usagePercent => usedBytes / totalBytes;

  Map<String, dynamic> toJson() => {
    'email': email,
    'displayName': displayName,
    'photoUrl': photoUrl,
    'isMaster': isMaster,
    'usedBytes': usedBytes,
    'totalBytes': totalBytes,
  };

  factory DriveAccount.fromJson(Map<String, dynamic> json) => DriveAccount(
    email: json['email'],
    displayName: json['displayName'],
    photoUrl: json['photoUrl'] ?? '',
    isMaster: json['isMaster'],
    usedBytes: json['usedBytes'] ?? 0,
    totalBytes: json['totalBytes'] ?? 15 * 1024 * 1024 * 1024,
  );
}