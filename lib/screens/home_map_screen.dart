import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/foundation.dart'
    show kIsWeb, kDebugMode, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/cupertino.dart'
    show CupertinoButton, CupertinoIcons, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_maps_cluster_manager_2/google_maps_cluster_manager_2.dart'
    as cm;
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
import 'package:google_maps_flutter/google_maps_flutter.dart'
    hide Cluster, ClusterManager;
import 'package:url_launcher/url_launcher.dart';
import '../core/services/application_service.dart';
import '../services/app_language.dart';
import '../models/category.dart';
import '../services/reference_data_service.dart';
import '../utils/category_icons.dart';
import '../widgets/reference_pickers.dart';
import '../services/location_service.dart';
import '../services/job_location_resolver.dart';
import '../services/job_moderation_service.dart';
import '../services/theme_service.dart';
import 'add_job_screen.dart' hide LatLng;
import 'auth_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import '../utils/contact_utils.dart';
import '../utils/salary_utils.dart';
import '../services/perks_service.dart';
import '../utils/vip_utils.dart';
import '../widgets/ad_banner.dart';
import '../widgets/fade_slide_in.dart';
import '../widgets/language_theme_controls.dart';

class _JobClusterItem with cm.ClusterItem {
  final Map<String, dynamic> job;
  final LatLng point;

  _JobClusterItem({required this.job, required this.point});

  @override
  LatLng get location => point;
}

Widget _buildMarkerWidget(Map<String, dynamic> job, {bool dark = false}) {
  // Safe bool parse for VIP/Verified status
  final isVip = isJobVipActive(job) || job['is_verified'] == true;

  final salary = formatSalaryCompact(parseSalary(job), empty: appLang.translate('salary_negotiable'));

  final fg = isVip
      ? Colors.white
      : (dark ? Colors.white : const Color(0xFF0F172A));
  final category = ReferenceDataService.instance.categoryOfJob(job);
  final icon = iconForCategory(category);
  // Each category gets its own soft hue so the map is easier to scan.
  const hues = [
    Color(0xFF007AFF),
    Color(0xFF7C3AED),
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEF4444),
    Color(0xFFEC4899),
    Color(0xFF14B8A6),
  ];
  final hue = hues[icon.codePoint % hues.length];

  // The outer margin gives the shadow room inside the captured bitmap;
  // without it the blur was cut off into a visible rectangle.
  return Container(
    margin: const EdgeInsets.all(10),
    padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
    decoration: BoxDecoration(
      color: isVip
          ? const Color(0xFF007AFF)
          : (dark ? const Color(0xFF1C1C1E) : Colors.white),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(
        color: isVip
            ? const Color(0xFF0A60D6)
            : (dark ? const Color(0xFF48484A) : const Color(0xFFE5E5EA)),
        width: 1,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withOpacity(0.18),
          blurRadius: 5,
          offset: const Offset(0, 2),
        ),
      ],
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: isVip ? Colors.white : hue,
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 15,
            color: isVip ? const Color(0xFF007AFF) : Colors.white,
          ),
        ),
        const SizedBox(width: 7),
        Text(
          salary,
          style: TextStyle(
            color: fg,
            fontSize: 13,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.1,
          ),
        ),
        if (isVip) ...[
          const SizedBox(width: 5),
          const Icon(CupertinoIcons.checkmark_seal_fill, size: 14, color: Colors.white),
        ],
      ],
    ),
  );
}

/// Muted dark Google Maps style used while the app is in dark mode.
const String _darkMapStyle = '''[
{"elementType":"geometry","stylers":[{"color":"#1c1c1e"}]},
{"elementType":"labels.text.fill","stylers":[{"color":"#8e8e93"}]},
{"elementType":"labels.text.stroke","stylers":[{"color":"#1c1c1e"}]},
{"featureType":"administrative","elementType":"geometry","stylers":[{"color":"#3a3a3c"}]},
{"featureType":"poi","elementType":"geometry","stylers":[{"color":"#242426"}]},
{"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#1f2a22"}]},
{"featureType":"road","elementType":"geometry","stylers":[{"color":"#2c2c2e"}]},
{"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#3a3a3c"}]},
{"featureType":"transit","elementType":"geometry","stylers":[{"color":"#242426"}]},
{"featureType":"water","elementType":"geometry","stylers":[{"color":"#0b1b2b"}]}
]''';

class HomeMapScreen extends StatefulWidget {
  final String? flashMessage;

  const HomeMapScreen({super.key, this.flashMessage});

  @override
  State<HomeMapScreen> createState() => _HomeMapScreenState();
}

class _HomeMapScreenState extends State<HomeMapScreen> {
  static const LatLng _bakuYouthHubCenter = LatLng(40.3800, 49.8450);
  static const String _iosBannerAdUnitId =
      'ca-app-pub-7785740776753328/4600628474';
  static const String _androidBannerAdUnitId =
      'ca-app-pub-7785740776753328/9702655531';
  // Google-un rəsmi test banner ID-ləri (debug zamanı öz reklamına basmamaq üçün)
  static const String _iosTestBannerAdUnitId =
      'ca-app-pub-3940256099942544/2934735716';
  static const String _androidTestBannerAdUnitId =
      'ca-app-pub-3940256099942544/6300978111';

  static String get _bannerAdUnitId {
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    if (kDebugMode) {
      return isAndroid ? _androidTestBannerAdUnitId : _iosTestBannerAdUnitId;
    }
    return isAndroid ? _androidBannerAdUnitId : _iosBannerAdUnitId;
  }

  final ApplicationService _applicationService = ApplicationService();
  final JobModerationService _moderationService = JobModerationService();
  final TextEditingController _searchController = TextEditingController();

  GoogleMapController? _mapController;
  bool _isMapReady = false;
  LatLng _mapCenter = _bakuYouthHubCenter;
  LatLng? _currentUserLocation;
  double _currentZoom = 12.8;
  bool _isMapLoading = true;
  String? _mapDebugMessage;
  bool _isJobsLoading = false;
  MapType _currentMapType = MapType.normal;
  bool _isFilterOpen = false;
  JobCategory? _selectedCategory;
  String _selectedJobType = 'all';
  double _radiusKm = 30.0;
  static const double _salaryMin = 0;
  static const double _salaryMax = 10000;
  static const int _salaryDivisions = 100; // 100 ₼ addım
  RangeValues _salaryRange = const RangeValues(_salaryMin, _salaryMax);
  bool _showOnlyVerified = false;
  final Map<String, BitmapDescriptor> _singleMarkerIcons = {};
  final Map<String, BitmapDescriptor> _clusterBadgeIcons = {};
  final Map<String, BitmapDescriptor> _jobBadgeIcons = {};
  Set<Marker> _jobMarkers = {};
  Set<Marker> _clusterMarkers = {};
  late final cm.ClusterManager<_JobClusterItem> _clusterManager;
  StreamSubscription<List<Map<String, dynamic>>>? _jobsSubscription;
  StreamSubscription<supabase.AuthState>? _authStateSubscription;
  Timer? _jobsRefreshTimer;
  String? _selectedJobId;
  OverlayEntry? _jobDetailOverlayEntry;
  bool _pendingCameraFitToMarkers = false;
  bool _didInitialFit = false;
  // Set once the user touches/scrolls the map: from then on the camera is
  // theirs and only an explicit filter change may re-fit it.
  bool _userTouchedMap = false;
  bool _pendingClusterSync = false;

  final ReferenceDataService _ref = ReferenceDataService.instance;

  List<Map<String, dynamic>> _allJobs = [];
  Set<String> _blockedEmployerIds = {};

  @override
  void initState() {
    super.initState();
    _clusterManager = cm.ClusterManager<_JobClusterItem>(
      const [],
      _updateClusterMarkers,
      markerBuilder: _clusterMarkerBuilder,
      stopClusteringZoom: 17.0,
      extraPercent: 0.20,
    );
    appLang.addListener(_onLanguageChanged);
    _ref.addListener(_onLanguageChanged);
    _ref.load();
    // Rebuild the sign-in/profile entry whenever the auth state changes.
    _authStateSubscription =
        supabase.Supabase.instance.client.auth.onAuthStateChange.listen((_) {
      if (!kIsWeb) PerksService.instance.refresh();
      if (mounted) setState(() {});
    });
    if (!kIsWeb) {
      // The banner widget hides itself for users who bought "Reklamsız".
      PerksService.instance.refresh();
    }
    _loadUserLocation();
    _initializeJobs();
    _jobsRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) {
        _fetchMapJobs();
      }
    });
    Future<void>.delayed(const Duration(seconds: 8)).then((_) {
      if (!mounted || _isMapReady || (_mapDebugMessage?.isNotEmpty ?? false)) {
        return;
      }
      _setMapDebugMessage(
        'Google Maps has not initialized yet. Check the iOS API key and native startup logs.',
      );
    });
    if (widget.flashMessage != null && widget.flashMessage!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.flashMessage!)),
        );
      });
    }
  }

  Future<void> _initializeJobs() async {
    try {
      _blockedEmployerIds = await _moderationService.loadBlockedEmployerIds();
      if (!mounted) return;
      await _fetchMapJobs();
      if (!mounted) return;
      _listenToJobs();
    } catch (error) {
      debugPrint('Could not initialize job moderation: $error');
      _setMapDebugMessage(
          'Job moderation settings could not be loaded: $error');
    }
  }

  @override
  void dispose() {
    appLang.removeListener(_onLanguageChanged);
    _ref.removeListener(_onLanguageChanged);
    _jobsSubscription?.cancel();
    _authStateSubscription?.cancel();
    _jobsRefreshTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onLanguageChanged() {
    if (mounted) setState(() {});
  }

  void _setMapDebugMessage(String message) {
    debugPrint('[GoogleMaps][MapScreen] $message');
    if (!mounted) return;
    setState(() {
      _mapDebugMessage = message;
    });
  }

  void _clearMapDebugMessage() {
    if (!mounted || _mapDebugMessage == null) return;
    setState(() {
      _mapDebugMessage = null;
    });
  }

  Future<void> _fetchMapJobs() async {
    if (_isJobsLoading) return;
    if (mounted) setState(() => _isJobsLoading = true);

    try {
      debugPrint(
          'MAP FETCH QUERY: from("jobs").select("*") with no strict status/is_approved filters; in-memory filtering happens after fetch.');
      final response =
          await supabase.Supabase.instance.client.from('jobs').select('*');
      debugPrint('TOTAL JOBS FROM SUPABASE: ${response.length}');

      final rawJobs = List<Map<String, dynamic>>.from(response);
      for (final job in rawJobs) {
        debugPrint(
          'MAP RAW JOB: title=${job['title'] ?? job['business_name'] ?? job['company_name'] ?? 'unknown'}, '
          'status=${job['status']}, ad_status=${job['ad_status']}, '
          'lat=${job['latitude'] ?? job['lat']}, lng=${job['longitude'] ?? job['lng']}',
        );
      }
      final jobs = _normalizeJobs(rawJobs);
      final activeJobs = jobs.where(_shouldShowJobOnMap).toList();
      final filteredJobsPreview = _filteredJobs;
      final jobsMissingCoords =
          rawJobs.where((job) => _rawJobMissingCoordinates(job)).toList();
      debugPrint(
        'MAP FETCH COUNT: raw=${rawJobs.length}, active=${activeJobs.length}, filtered=${filteredJobsPreview.length}, '
        'markerSource=${filteredJobsPreview.length}, missingCoords=${jobsMissingCoords.length}',
      );
      debugPrint(
          'MAP FETCH JOBS MISSING COORDS: ${jobsMissingCoords.map(_jobDebugLabel).join(', ')}');
      _allJobs = activeJobs;
      _clearMapDebugMessage();
      await _refreshVisibleJobMarkers();
    } catch (error) {
      debugPrint('Error fetching jobs: $error');
      _setMapDebugMessage('Job fetch error: $error');
      _allJobs = [];
      await _refreshVisibleJobMarkers();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(appLang
                .translateWithArgs('jobs_load_failed', {'message': '$error'}))),
      );
    }

    if (!mounted) return;
    setState(() => _isJobsLoading = false);
    debugPrint('LOADED JOBS COUNT: ${_allJobs.length}');
  }

  void _listenToJobs() {
    _jobsSubscription?.cancel();
    _jobsSubscription = supabase.Supabase.instance.client
        .from('jobs')
        .stream(primaryKey: ['id']).listen((rows) async {
      final normalizedJobs = _normalizeJobs(rows);
      final jobs = normalizedJobs.where(_shouldShowJobOnMap).toList();
      final missingCoords = rows
          .where((job) =>
              _rawJobMissingCoordinates(Map<String, dynamic>.from(job)))
          .toList();
      debugPrint(
        'MAP STREAM COUNT: raw=${rows.length}, active=${jobs.length}, filtered=${_filteredJobs.length}, markerSource=${_filteredJobs.length}, missingCoords=${missingCoords.length}',
      );
      debugPrint(
        'MAP STREAM JOBS MISSING COORDS: ${missingCoords.map((job) => _jobDebugLabel(Map<String, dynamic>.from(job))).join(', ')}',
      );
      if (!mounted) return;
      _clearMapDebugMessage();
      setState(() {
        _allJobs = jobs;
        _isJobsLoading = false;
      });
      await _refreshVisibleJobMarkers();
    }, onError: (error) {
      debugPrint('Jobs stream error: $error');
      _setMapDebugMessage('Jobs stream error: $error');
    });
  }

  /// Rebuilds markers. The camera is only re-fitted for the very first load
  /// or when the user changed a filter ([fit]); background refreshes (30 s
  /// timer, realtime updates) must never move the map under the user's hands.
  Future<void> _refreshVisibleJobMarkers({bool fit = false}) async {
    final filteredJobs = _filteredJobs;
    debugPrint(
        'MAP REFRESH PIPELINE: filteredJobs=${filteredJobs.length}, markerSource=${filteredJobs.length}');
    await _rebuildJobMarkers(filteredJobs);
    _syncClusterItems();
    if (fit || (!_didInitialFit && !_userTouchedMap)) {
      await _fitMapToVisibleJobs(filteredJobs);
    }
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _rebuildJobMarkers(List<Map<String, dynamic>> jobsList) async {
    final Set<Marker> newMarkers = {};

    for (var job in jobsList) {
      final point = _jobPoint(job);

      if (point != null) {
        final isVip = _jobIsVipActive(job);
        final jobId = job['id']?.toString() ?? UniqueKey().toString();
        final salaryLabel = formatSalaryCompact(parseSalary(job), empty: appLang.translate('salary_negotiable'));
        final categoryIcon = _markerCategoryIcon(job);
        final markerKey =
            '$salaryLabel|$isVip|$_isDark|${categoryIcon.codePoint}|${categoryIcon.fontFamily}|${categoryIcon.fontPackage}';
        final icon = _jobBadgeIcons[markerKey] ??= await _buildPillMarker(job);
        newMarkers.add(
          Marker(
            markerId: MarkerId(jobId),
            position: point,
            infoWindow: InfoWindow.noText,
            icon: icon,
            onTap: () => _showJobBottomSheet(job),
          ),
        );
      } else {
        print(
            'MAP MARKER SKIPPED: job=${_jobDebugLabel(job)} lat=${job['latitude']} lng=${job['longitude']} district=${job['district']} address=${job['address']}');
      }
    }

    if (!mounted) return;
    setState(() {
      _jobMarkers = Set<Marker>.from(newMarkers);
      _clusterMarkers = Set<Marker>.from(newMarkers);
    });
    debugPrint('MAP MARKERS REBUILT: ${newMarkers.length}');
  }

  List<Map<String, dynamic>> _normalizeJobs(
      List<Map<String, dynamic>> rawJobs) {
    return rawJobs.map((job) {
      final normalizedJob = Map<String, dynamic>.from(job);
      normalizedJob['business_name'] ??= normalizedJob['company_name'] ??
          normalizedJob['company'] ??
          normalizedJob['title'];
      normalizedJob['company_name'] ??= normalizedJob['business_name'];
      normalizedJob['district'] ??= normalizedJob['area'] ?? '';
      normalizedJob['instagram'] ??= normalizedJob['instagram_url'] ?? '';
      normalizedJob['phone_whatsapp'] ??= normalizedJob['phone'] ??
          normalizedJob['whatsapp'] ??
          normalizedJob['phone_number'] ??
          '';
      normalizedJob['contact_person'] ??= normalizedJob['contact_name'] ?? '';
      normalizedJob['has_vacancy'] ??= normalizedJob['is_vacancy'] ?? true;
      normalizedJob['is_vacancy'] ??= normalizedJob['has_vacancy'] ?? true;
      normalizedJob['salary'] ??= normalizedJob['salary_amount'];
      normalizedJob['schedule'] ??= normalizedJob['employment_type'] ??
          normalizedJob['job_type'] ??
          'Tam iş günü';
      normalizedJob['job_type'] ??= normalizedJob['schedule'];
      normalizedJob['response_status'] ??= normalizedJob['response'] ?? '';
      normalizedJob['ad_status'] ??= normalizedJob['status'] ?? '';
      normalizedJob['is_active'] ??= _jobBool(normalizedJob['is_active']) ||
          ['active', 'approved'].contains(
              normalizedJob['ad_status']?.toString().toLowerCase().trim()) ||
          [
            'active',
            'approved'
          ].contains(normalizedJob['status']?.toString().toLowerCase().trim());
      normalizedJob['last_checked_at'] ??=
          normalizedJob['updated_at'] ?? normalizedJob['created_at'];
      final adStatus =
          normalizedJob['ad_status']?.toString().toLowerCase().trim() ?? '';
      final hasVacancy = _jobHasVacancy(normalizedJob);
      normalizedJob['is_verified'] ??=
          (adStatus == 'active' || isJobVipActive(normalizedJob)) &&
              hasVacancy;

      final resolved = JobLocationResolver.resolve(
        district: normalizedJob['district']?.toString(),
        address: normalizedJob['address']?.toString(),
        latitude:
            _safeParseDouble(normalizedJob['latitude'] ?? normalizedJob['lat']),
        longitude: _safeParseDouble(
            normalizedJob['longitude'] ?? normalizedJob['lng']),
      );
      normalizedJob['latitude'] ??= resolved.latitude;
      normalizedJob['longitude'] ??= resolved.longitude;
      normalizedJob['point'] ??= resolved;

      if (_rawJobMissingCoordinates(job)) {
        debugPrint(
          'JOB SKIPPED (INVALID COORDS): '
          'ID=${normalizedJob['id']}, '
          'title=${normalizedJob['title']}, '
          'lat=${normalizedJob['latitude']}, lng=${normalizedJob['longitude']}',
        );
      }
      return normalizedJob;
    }).toList();
  }

  bool _shouldShowJobOnMap(Map<String, dynamic> job) {
    final employerId = _jobEmployerId(job);
    if (employerId != null && _blockedEmployerIds.contains(employerId)) {
      return false;
    }
    final adStatus = _jobText(job, 'ad_status', _jobText(job, 'status', ''))
        .toLowerCase()
        .trim();
    if (adStatus == 'rejected' || adStatus == 'deleted') return false;
    if (!_jobHasVacancy(job)) return false;
    final isActiveFlag = _jobBool(job['is_active']);
    return adStatus == 'active' ||
        adStatus == 'approved' ||
        isActiveFlag ||
        isJobVipActive(job);
  }

  String? _jobEmployerId(Map<String, dynamic> job) {
    final value = job['owner_id'] ?? job['created_by'] ?? job['user_id'];
    final employerId = value?.toString().trim();
    return employerId == null || employerId.isEmpty ? null : employerId;
  }

  bool _rawJobMissingCoordinates(Map<String, dynamic> job) {
    final lat = _safeParseDouble(job['latitude'] ?? job['lat']);
    final lng = _safeParseDouble(job['longitude'] ?? job['lng']);
    return lat == null || lng == null || lat == 0.0 || lng == 0.0;
  }

  String _jobDebugLabel(Map<String, dynamic> job) {
    final id = job['id']?.toString() ?? '?';
    final title =
        _jobText(job, 'title', _jobText(job, 'business_name', 'unknown'));
    return '$id:$title';
  }

  Future<void> _loadUserLocation() async {
    try {
      final position = await LocationService.GetCurrentLocation();
      if (position != null) {
        _currentUserLocation = LatLng(position.latitude, position.longitude);
        _mapCenter = _currentUserLocation!;
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isMapLoading = false);
      }
    }
  }

  void _toggleMapType() {
    setState(() {
      _currentMapType = _currentMapType == MapType.normal
          ? MapType.satellite
          : MapType.normal;
    });
  }

  Future<void> _recenterMyLocation() async {
    final target = _currentUserLocation ?? _mapCenter;
    if (_isMapReady && _mapController != null) {
      await _mapController!.animateCamera(
        CameraUpdate.newLatLngZoom(target, 14.5),
      );
    }
  }

  void _moveTo(LatLng target, double zoom) {
    if (_isMapReady && _mapController != null) {
      _mapController!.animateCamera(
        CameraUpdate.newLatLngZoom(target, zoom.toDouble()),
      );
    }
  }

  double _calculateDistance(LatLng first, LatLng second) {
    const degreesToRadians = 0.017453292519943295;
    final value = 0.5 -
        math.cos((second.latitude - first.latitude) * degreesToRadians) / 2 +
        math.cos(first.latitude * degreesToRadians) *
            math.cos(second.latitude * degreesToRadians) *
            (1 -
                math.cos(
                    (second.longitude - first.longitude) * degreesToRadians)) /
            2;
    return 12742 * math.asin(math.sqrt(value));
  }

  String _jobText(Map<String, dynamic> job, String key, String fallback) {
    final value = job[key]?.toString().trim();
    return value == null || value.isEmpty ? fallback : value;
  }

  double? _safeParseDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    final text = value.toString().trim().replaceAll(',', '.');
    return double.tryParse(text);
  }

  String _jobSalaryString(Map<String, dynamic> job) {
    return formatSalaryDisplay(parseSalary(job), empty: appLang.translate('salary_negotiable'));
  }

  String _jobBusinessName(Map<String, dynamic> job) {
    return _jobText(job, 'business_name',
        _jobText(job, 'company_name', _jobText(job, 'title', 'Şirkət')));
  }

  String _jobDistrict(Map<String, dynamic> job) => _ref.districtLabel(job);

  String _jobSchedule(Map<String, dynamic> job) {
    return _jobText(
        job,
        'schedule',
        _jobText(
            job, 'job_type', _jobText(job, 'employment_type', 'Tam iş günü')));
  }

  String _jobPhoneWhatsapp(Map<String, dynamic> job) {
    return _jobText(job, 'phone_whatsapp',
        _jobText(job, 'phone', _jobText(job, 'whatsapp', '')));
  }

  String _jobInstagram(Map<String, dynamic> job) {
    return _jobText(job, 'instagram', '');
  }

  bool _jobHasVacancy(Map<String, dynamic> job) {
    final value = job['has_vacancy'] ?? job['is_vacancy'] ?? true;
    if (value is bool) return value;
    final normalized = value.toString().trim().toLowerCase();
    return ['true', '1', 'yes', 'y'].contains(normalized);
  }

  bool _jobBool(dynamic value) {
    if (value is bool) return value;
    return ['true', '1', 'yes', 'y']
        .contains(value?.toString().toLowerCase().trim());
  }

  bool _jobIsVerified(Map<String, dynamic> job) {
    final adStatus =
        _jobText(job, 'ad_status', _jobText(job, 'status', '')).toLowerCase();
    return adStatus == 'active' && _jobHasVacancy(job);
  }

  bool _jobIsVipActive(Map<String, dynamic> job) => isJobVipActive(job);

  String _jobResponseStatus(Map<String, dynamic> job) {
    return _jobText(job, 'response_status', '');
  }

  String _jobAddress(Map<String, dynamic> job) {
    return _jobText(job, 'address', appLang.translate('city_baku'));
  }

  String _jobLocationSummary(Map<String, dynamic> job) {
    final district = _jobDistrict(job).trim();
    final address = _jobAddress(job).trim();
    if (district.isNotEmpty && address.isNotEmpty) {
      return '$district • $address';
    }
    return district.isNotEmpty ? district : address;
  }

  String _jobContactPerson(Map<String, dynamic> job) {
    return _jobText(job, 'contact_person', '');
  }

  Future<void> _launchInstagram(String instagram) async {
    if (instagram.trim().isEmpty) return;
    final value = instagram.trim();
    final uri = value.startsWith('http')
        ? Uri.parse(value)
        : Uri.parse('https://instagram.com/${value.replaceAll('@', '')}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  String _jobSalaryLabel(Map<String, dynamic> job) {
    return formatSalaryDisplay(parseSalary(job), empty: appLang.translate('salary_negotiable'));
  }

  List<Map<String, dynamic>> get _jobs => _filteredJobs;

  List<_JobClusterItem> _buildClusterItems() {
    final entries = <MapEntry<Map<String, dynamic>, LatLng>>[];
    for (final job in _jobs) {
      final point = _jobPoint(job);
      if (point != null && _shouldShowJobOnMap(job)) {
        entries.add(MapEntry(job, point));
      }
    }

    // Jobs sharing (almost) the same coordinate would stack exactly on top of
    // each other even at max zoom, so fan them out on small rings (~8-20 m).
    final groups = <String, List<MapEntry<Map<String, dynamic>, LatLng>>>{};
    for (final entry in entries) {
      final key =
          '${entry.value.latitude.toStringAsFixed(5)},${entry.value.longitude.toStringAsFixed(5)}';
      groups.putIfAbsent(key, () => []).add(entry);
    }

    final items = <_JobClusterItem>[];
    for (final group in groups.values) {
      if (group.length == 1) {
        items.add(
            _JobClusterItem(job: group.first.key, point: group.first.value));
        continue;
      }
      group.sort((a, b) => (a.key['id']?.toString() ?? '')
          .compareTo(b.key['id']?.toString() ?? ''));
      final center = group.first.value;
      for (var i = 0; i < group.length; i++) {
        final ring = 1 + i ~/ 8;
        final slotsInRing = 8;
        final angle = 2 * math.pi * (i % slotsInRing) / slotsInRing +
            (ring.isEven ? math.pi / slotsInRing : 0);
        final radiusMeters = 8.0 * ring + 4.0;
        final dLat = radiusMeters * math.sin(angle) / 111320.0;
        final dLng = radiusMeters *
            math.cos(angle) /
            (111320.0 * math.cos(center.latitude * math.pi / 180.0));
        items.add(_JobClusterItem(
          job: group[i].key,
          point: LatLng(center.latitude + dLat, center.longitude + dLng),
        ));
      }
    }
    return items;
  }

  void _syncClusterItems() {
    final items = _buildClusterItems();
    if (!_isMapReady || _mapController == null) {
      _pendingClusterSync = true;
      debugPrint(
          'MAP CLUSTER SYNC DEFERRED: map not ready yet, items=${items.length}');
      return;
    }
    _pendingClusterSync = false;
    _clusterManager.setItems(items);
    _clusterManager.updateMap();
  }

  void _updateClusterMarkers(Set<Marker> markers) {
    if (!mounted) return;
    setState(() {
      _clusterMarkers = markers;
      _jobMarkers = {};
    });
    debugPrint('MAP CLUSTER MARKERS UPDATED: ${markers.length}');
  }

  Future<void> _fitMapToVisibleJobs([List<Map<String, dynamic>>? jobs]) async {
    final visibleJobs = jobs ?? _filteredJobs;
    final points = visibleJobs.map(_jobPoint).whereType<LatLng>().toList();
    if (points.isEmpty) {
      debugPrint('MAP CAMERA FIT SKIPPED: no parsed job coordinates');
      return;
    }

    final controller = _mapController;
    if (!_isMapReady || controller == null) {
      _pendingCameraFitToMarkers = true;
      debugPrint(
          'MAP CAMERA FIT DEFERRED: map not ready yet, points=${points.length}');
      return;
    }

    _pendingCameraFitToMarkers = false;
    if (points.isNotEmpty) _didInitialFit = true;
    try {
      if (points.length == 1) {
        final target = points.first;
        await controller.animateCamera(
          CameraUpdate.newLatLngZoom(target, 14.5),
        );
        if (!mounted || !_isMapReady || !identical(_mapController, controller))
          return;
        debugPrint(
            'MAP CAMERA FIT: single point lat=${target.latitude}, lng=${target.longitude}');
        return;
      }

      double south = points.first.latitude;
      double north = points.first.latitude;
      double west = points.first.longitude;
      double east = points.first.longitude;

      for (final point in points.skip(1)) {
        south = math.min(south, point.latitude);
        north = math.max(north, point.latitude);
        west = math.min(west, point.longitude);
        east = math.max(east, point.longitude);
      }

      final bounds = LatLngBounds(
        southwest: LatLng(south, west),
        northeast: LatLng(north, east),
      );

      await controller.animateCamera(
        CameraUpdate.newLatLngBounds(bounds, 56),
      );
      if (!mounted || !_isMapReady || !identical(_mapController, controller))
        return;
      debugPrint(
          'MAP CAMERA FIT: points=${points.length}, bounds=SW($south,$west) NE($north,$east)');
    } catch (error) {
      final fallback = points.first;
      debugPrint('MAP CAMERA FIT FAILED: $error');
      if (!mounted || !_isMapReady || !identical(_mapController, controller))
        return;
      await controller.animateCamera(
        CameraUpdate.newLatLngZoom(fallback, 13.8),
      );
    }
  }

  String _singleMarkerKey(String salaryLabel, IconData icon) {
    return '$salaryLabel|${icon.codePoint}|${icon.fontFamily}|${icon.fontPackage}';
  }

  String _clusterBadgeKey(int count) => 'cluster|$count';

  Future<BitmapDescriptor> _buildPillMarker(Map<String, dynamic> job) async {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      throw StateError('No overlay available for marker rendering');
    }

    // Render at 4x so markers stay crisp on 3x phone screens; the logical
    // size is passed to BitmapDescriptor so they are not drawn 4x too big.
    const double pixelRatio = 4.0;

    final GlobalKey boundaryKey = GlobalKey();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (overlayContext) {
        return Positioned(
          left: -10000,
          top: -10000,
          child: Material(
            color: Colors.transparent,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: RepaintBoundary(
                key: boundaryKey,
                child: _buildMarkerWidget(job, dark: _isDark),
              ),
            ),
          ),
        );
      },
    );

    overlay.insert(entry);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = boundaryKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('Failed to locate marker boundary');
      }

      final ui.Image image = await boundary.toImage(
        pixelRatio: pixelRatio,
      );
      final ByteData? byteData =
          await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Failed to encode marker bitmap');
      }
      return BitmapDescriptor.bytes(
        byteData.buffer.asUint8List(),
        width: boundary.size.width,
        height: boundary.size.height,
      );
    } finally {
      entry.remove();
    }
  }

  Future<Marker> _clusterMarkerBuilder(
      cm.Cluster<_JobClusterItem> cluster) async {
    if (cluster.isMultiple) {
      final key = _clusterBadgeKey(cluster.count);
      final icon = _clusterBadgeIcons[key] ??=
          BitmapDescriptor.bytes(
            await createClusterBadgeMarker(cluster.count),
            width: 36,
            height: 36,
          );
      return Marker(
        markerId: MarkerId(cluster.getId()),
        position: cluster.location,
        anchor: const Offset(0.5, 0.5),
        icon: icon,
        infoWindow: InfoWindow.noText,
        onTap: () {
          final targetZoom = (_currentZoom + 2.0).clamp(0.0, 18.0).toDouble();
          _moveTo(cluster.location, targetZoom);
        },
      );
    }

    final item = cluster.items.first;
    final job = item.job;
    final jobId = job['id']?.toString() ?? cluster.getId();
    final isVip = _jobIsVipActive(job);
    final salaryLabel = formatSalaryCompact(parseSalary(job), empty: appLang.translate('salary_negotiable'));
    final categoryIcon = _markerCategoryIcon(job);
    final icon = _singleMarkerIcons[
            '$salaryLabel|$isVip|$_isDark|${categoryIcon.codePoint}|${categoryIcon.fontFamily}|${categoryIcon.fontPackage}'] ??=
        await _buildPillMarker(job);

    return Marker(
      markerId: MarkerId(jobId),
      position: item.location,
      anchor: const Offset(0.5, 1.0),
      icon: icon,
      infoWindow: InfoWindow.noText,
      onTap: () {
        setState(() => _selectedJobId = jobId);
        _showJobBottomSheet(job);
      },
    );
  }

  Future<Uint8List> createClusterBadgeMarker(int count) async {
    final label = count.toString();
    final textStyle = const TextStyle(
      color: Color(0xFF0F172A),
      fontSize: 11,
      fontWeight: FontWeight.w800,
    );
    final textPainter = TextPainter(
      text: TextSpan(text: label, style: textStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const double width = 36;
    const double height = 36;
    const double padding = 2;
    const double circleSize = 32;
    const double pixelRatio = 4.0;

    canvas.scale(pixelRatio, pixelRatio);
    canvas.translate(padding, padding);

    final bgPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = const Color(0xFF007AFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;

    final center = const Offset(circleSize / 2, circleSize / 2);
    canvas.drawCircle(center, circleSize / 2, bgPaint);
    canvas.drawCircle(center, circleSize / 2, borderPaint);

    final iconPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(Icons.layers.codePoint),
        style: TextStyle(
          fontFamily: Icons.layers.fontFamily,
          package: Icons.layers.fontPackage,
          color: const Color(0xFF007AFF),
          fontSize: 11,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final contentWidth = iconPainter.width + 3 + textPainter.width;
    final startX = (circleSize - contentWidth) / 2;
    final iconY = (circleSize - iconPainter.height) / 2 - 0.5;
    final textY = (circleSize - textPainter.height) / 2 - 0.5;

    iconPainter.paint(canvas, Offset(startX, iconY));
    textPainter.paint(
      canvas,
      Offset(startX + iconPainter.width + 3, textY),
    );

    final image = await recorder.endRecording().toImage(
          (width * pixelRatio).ceil(),
          (height * pixelRatio).ceil(),
        );
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  LatLng? _jobPoint(Map<String, dynamic> job) {
    final point = job['point'];
    if (point is LatLng) return point;
    final latitude = (job['latitude'] ?? job['lat']);
    final longitude = (job['longitude'] ?? job['lng']);
    final lat = _safeParseDouble(latitude) ?? 0.0;
    final lng = _safeParseDouble(longitude) ?? 0.0;
    if (lat == 0.0 || lng == 0.0) return null;
    return LatLng(lat, lng);
  }

  IconData _jobIcon(Map<String, dynamic> job) {
    return job['icon'] is IconData
        ? job['icon'] as IconData
        : Icons.work_outline_rounded;
  }

  IconData _markerCategoryIcon(Map<String, dynamic> job) =>
      iconForCategory(_ref.categoryOfJob(job));

  List<Map<String, dynamic>> get _filteredJobs =>
      _buildFilteredJobsWithDiagnostics();

  List<Map<String, dynamic>> _buildFilteredJobsWithDiagnostics() {
    final query = _searchController.text.toLowerCase().trim();
    var coordinateRejected = 0;
    var statusRejected = 0;
    var categoryRejected = 0;
    var queryRejected = 0;
    var distanceRejected = 0;
    var jobTypeRejected = 0;
    var salaryRejected = 0;
    var verifiedRejected = 0;
    final filteredJobs = <Map<String, dynamic>>[];

    for (final job in _allJobs) {
      final point = _jobPoint(job);
      if (point == null) {
        coordinateRejected++;
        continue;
      }

      if (!_shouldShowJobOnMap(job)) {
        statusRejected++;
        continue;
      }

      final title = _jobText(job, 'title', 'Vakansiya').toLowerCase();
      final company = _jobText(job, 'company_name', 'Şirkət').toLowerCase();
      final category = _jobCategory(job).toLowerCase();
      final district = _jobText(job, 'district', '').toLowerCase();
      final distance = _calculateDistance(_mapCenter, point);

      if (!_categoryMatches(job)) {
        categoryRejected++;
        continue;
      }

      if (!(query.isEmpty ||
          title.contains(query) ||
          company.contains(query) ||
          category.contains(query) ||
          district.contains(query))) {
        queryRejected++;
        continue;
      }

      if (distance > _radiusKm) {
        distanceRejected++;
        continue;
      }

      if (!(_selectedJobType == 'all' ||
          _jobText(job, 'job_type', 'Tam iş günü') == _selectedJobType)) {
        jobTypeRejected++;
        continue;
      }

      final aboveMax =
          _salaryRange.end < _salaryMax ? _salaryRange.end : null;
      if (!salaryOverlaps(parseSalary(job),
          filterMin: _salaryRange.start, filterMax: aboveMax)) {
        salaryRejected++;
        continue;
      }

      if (_showOnlyVerified && job['is_verified'] != true) {
        verifiedRejected++;
        continue;
      }

      filteredJobs.add(job);
    }

    debugPrint(
      'MAP FILTER BREAKDOWN: total=${_allJobs.length}, filtered=${filteredJobs.length}, '
      'statusRejected=$statusRejected, categoryRejected=$categoryRejected, '
      'queryRejected=$queryRejected, distanceRejected=$distanceRejected, '
      'jobTypeRejected=$jobTypeRejected, salaryRejected=$salaryRejected, '
      'verifiedRejected=$verifiedRejected, coordinateRejected=$coordinateRejected, '
      'radiusKm=$_radiusKm, selectedCategory=$_selectedCategory, selectedJobType=$_selectedJobType, showOnlyVerified=$_showOnlyVerified, searchQuery="${_searchController.text.trim()}"',
    );

    return filteredJobs;
  }

  String _jobCategory(Map<String, dynamic> job) => _ref.categoryLabel(job);

  bool _categoryMatches(Map<String, dynamic> job) {
    final selected = _selectedCategory;
    if (selected == null) return true;
    return _ref.categoryMatches(job, selected);
  }

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;

  bool? _markersDrawnDark;

  /// Marker bitmaps are baked with the theme colours, so redraw them when the
  /// user switches between light and dark mode.
  void _redrawMarkersIfThemeChanged(bool isDark) {
    final previous = _markersDrawnDark;
    _markersDrawnDark = isDark;
    if (previous == null || previous == isDark) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshVisibleJobMarkers());
    });
  }

  Future<void> _centerAndShowJob(Map<String, dynamic> job) async {
    final point = _jobPoint(job);
    if (point == null) return;
    _showJobDetailsBottomSheet(job, isLoading: true);
    _moveTo(point, 16);
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 180));
    if (!mounted) return;
    _showJobDetailsBottomSheet(job);
  }

  void _showJobBottomSheet(Map<String, dynamic> job) {
    _centerAndShowJob(job);
  }

  Future<void> _applyForJob(Map<String, dynamic> job) async {
    Navigator.pop(context);

    try {
      final jobId = job['id']?.toString();
      if (jobId == null || jobId.isEmpty) {
        throw Exception(appLang.translate('job_data_not_found'));
      }
      if (await _applicationService.hasAlreadyApplied(jobId)) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(appLang.translate('job_already_applied'))),
        );
        return;
      }

      await _applicationService.applyForJob(jobId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${job['title']} ${appLang.translate('applied_msg')}'),
          backgroundColor: const Color(0xFF007AFF),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(appLang
              .translateWithArgs('job_apply_failed', {'message': '$error'})),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  /// Account entry in the top bar: a clearly visible "Daxil ol" button for
  /// guests, or the profile icon for signed-in users. Reuses the single
  /// auth-state check; rebuilds automatically via [_authStateSubscription].
  Widget _buildAccountButton() {
    final isSignedIn =
        supabase.Supabase.instance.client.auth.currentUser != null;

    Future<void> open() async {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              isSignedIn ? const ProfileScreen() : const AuthScreen(),
        ),
      );
      if (mounted) await _fetchMapJobs();
    }

    if (isSignedIn) {
      return Align(
        alignment: Alignment.centerLeft,
        child: IconButton(
          icon: Icon(
            CupertinoIcons.person_crop_circle,
            color: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFFE5E5EA)
                : const Color(0xFF3A3A3C),
          ),
          onPressed: open,
        ),
      );
    }

    // Guests get a clearly visible, full-width labeled button.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextButton.icon(
        onPressed: open,
        icon: const Icon(CupertinoIcons.person_crop_circle,
            size: 19, color: Color(0xFF007AFF)),
        label: Text(
          appLang.translate('auth_login'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF007AFF),
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          backgroundColor: const Color(0xFF007AFF).withOpacity(0.12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
    );
  }

  /// Returns true when a user is signed in. Guests see a sign-in prompt with
  /// a button that opens [AuthScreen]; on successful login they return to the
  /// map and the job list refreshes.
  Future<bool> _requireSignIn() async {
    if (supabase.Supabase.instance.client.auth.currentUser != null) {
      return true;
    }
    final signedIn = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog.adaptive(
        title: Text(appLang.translate('auth_login')),
        content: Text(appLang.translate('moderation_sign_in')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(appLang.translate('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(appLang.translate('auth_login')),
          ),
        ],
      ),
    );
    if (signedIn != true || !mounted) return false;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AuthScreen()),
    );
    final isSignedIn =
        supabase.Supabase.instance.client.auth.currentUser != null;
    if (isSignedIn && mounted) {
      await _fetchMapJobs();
    }
    return isSignedIn;
  }

  Future<void> _reportJob(Map<String, dynamic> job) async {
    final client = supabase.Supabase.instance.client;
    if (client.auth.currentUser == null) {
      await _requireSignIn();
      return;
    }

    final jobId = job['id']?.toString();
    if (jobId == null || jobId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(appLang.translate('report_failed'))),
      );
      return;
    }

    final detailsController = TextEditingController();
    String selectedReason = 'scam';
    final report = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog.adaptive(
          title: Text(appLang.translate('report_job_title')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedReason,
                decoration: InputDecoration(
                  labelText: appLang.translate('report_reason_label'),
                ),
                items: [
                  ('scam', 'report_reason_scam'),
                  ('misleading', 'report_reason_misleading'),
                  ('inappropriate', 'report_reason_inappropriate'),
                  ('contact_abuse', 'report_reason_contact_abuse'),
                  ('other', 'report_reason_other'),
                ]
                    .map(
                      (reason) => DropdownMenuItem(
                        value: reason.$1,
                        child: Text(appLang.translate(reason.$2)),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => selectedReason = value);
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: detailsController,
                maxLength: 1000,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: appLang.translate('report_details_hint'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(appLang.translate('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, {
                'reason': selectedReason,
                'details': detailsController.text.trim(),
              }),
              child: Text(appLang.translate('report_submit')),
            ),
          ],
        ),
      ),
    );
    if (report == null) return;
    final details = report['details'] ?? '';

    try {
      await _moderationService.reportJob(
        jobId: jobId,
        reason: report['reason']!,
        details: details.isEmpty ? null : details,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(appLang.translate('report_submitted'))),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${appLang.translate('report_failed')} $error'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _blockEmployer(Map<String, dynamic> job) async {
    final client = supabase.Supabase.instance.client;
    final employerId = _jobEmployerId(job);
    final userId = client.auth.currentUser?.id;
    if (userId == null) {
      await _requireSignIn();
      return;
    }
    if (employerId == null || employerId == userId) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog.adaptive(
        title: Text(appLang.translate('block_employer_title')),
        content: Text(appLang.translate('block_employer_message')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(appLang.translate('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(appLang.translate('block_employer')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _moderationService.blockEmployer(employerId);
      if (!mounted) return;
      setState(() {
        _blockedEmployerIds = {..._blockedEmployerIds, employerId};
        _allJobs = _allJobs
            .where((candidate) => _jobEmployerId(candidate) != employerId)
            .toList();
      });
      _dismissJobDetailsOverlay();
      await _refreshVisibleJobMarkers();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(appLang.translate('employer_blocked'))),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${appLang.translate('employer_block_failed')} $error'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appLang,
      builder: (context, child) {
        final isDark = _isDark;
        _redrawMarkersIfThemeChanged(isDark);
        final filteredJobs = _filteredJobs;
        Widget mapSurface;
        try {
          mapSurface = RepaintBoundary(
            child: _isMapLoading
                ? const Center(child: CircularProgressIndicator.adaptive())
                : Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) => _userTouchedMap = true,
                    onPointerSignal: (_) => _userTouchedMap = true,
                    child: GoogleMap(
                    initialCameraPosition: const CameraPosition(
                      target: _bakuYouthHubCenter,
                      zoom: 12.8,
                    ),
                    onMapCreated: (GoogleMapController controller) {
                      try {
                        _clusterManager.setMapId(controller.mapId);
                        setState(() {
                          _isMapReady = true;
                        });
                        _mapController = controller;
                        _clearMapDebugMessage();
                        if (!_userTouchedMap &&
                            (_pendingCameraFitToMarkers ||
                                _filteredJobs.isNotEmpty)) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) {
                              unawaited(_fitMapToVisibleJobs());
                            }
                          });
                        }
                        if (_pendingClusterSync || _filteredJobs.isNotEmpty) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) {
                              _syncClusterItems();
                            }
                          });
                        }
                      } catch (error) {
                        _setMapDebugMessage('Map initialization error: $error');
                      }
                    },
                    onCameraMove: (cameraPosition) {
                      try {
                        _currentZoom = cameraPosition.zoom;
                        _mapCenter = cameraPosition.target;
                        _clusterManager.onCameraMove(cameraPosition);
                      } catch (error) {
                        _setMapDebugMessage('Map camera update error: $error');
                      }
                    },
                    onCameraIdle: () {
                      try {
                        _syncClusterItems();
                      } catch (error) {
                        _setMapDebugMessage('Map cluster update error: $error');
                      }
                    },
                    markers: _clusterMarkers,
                    myLocationEnabled: true,
                    myLocationButtonEnabled: false,
                    zoomControlsEnabled: false,
                    mapToolbarEnabled: false,
                    compassEnabled: false,
                    mapType: _currentMapType,
                    style: isDark ? _darkMapStyle : null,
                  ),
                  ),
          );
        } catch (error) {
          _setMapDebugMessage('Map build error: $error');
          mapSurface = Container(
            color: const Color(0xFF0F172A),
            alignment: Alignment.center,
            child:
                const Icon(CupertinoIcons.map, color: Colors.white54, size: 44),
          );
        }

        return Scaffold(
          body: Stack(
            children: [
              Positioned.fill(child: mapSurface),
              if (_mapDebugMessage != null)
                Positioned(
                  left: 12,
                  right: 12,
                  top: MediaQuery.of(context).padding.top + 12,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.82),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: const Color(0xFFEF4444), width: 1.0),
                      ),
                      child: Text(
                        _mapDebugMessage!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: RepaintBoundary(
                    child: SafeArea(
                      child: Column(
                        children: [
                          _buildSearchBar(isDark),
                          _buildActionRow(isDark),
                          if (_isFilterOpen) _buildFilterPanel(isDark),
                          _buildCategoryList(isDark),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                // On the web the browser draws its own round handle on the far
                // right edge; keep the buttons clear of it.
                right: kIsWeb ? 44 : 16,
                bottom: kIsWeb ? 36 : 24,
                child: RepaintBoundary(
                  child: _buildMapActions(filteredJobs, isDark),
                ),
              ),
            ],
          ),
          bottomNavigationBar: kIsWeb
              ? null
              : ValueListenableBuilder<bool>(
                  valueListenable: PerksService.instance.noAds,
                  builder: (context, noAds, _) => noAds
                      ? const SizedBox.shrink()
                      : AdBannerBar(adUnitId: _bannerAdUnitId),
                ),
        );
      },
    );
  }

  /// iOS-style frosted glass: blurred translucent surface. Pure Flutter
  /// (BackdropFilter), so it behaves the same on Android; if a platform cannot
  /// blur behind the map it simply shows the translucent fill.
  Widget _frosted({
    required Widget child,
    required bool isDark,
    double radius = 14,
    double opacity = 0.84,
  }) {
    final base = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final borderRadius = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? 0.35 : 0.10),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: base.withOpacity(opacity),
              borderRadius: borderRadius,
              border: Border.all(
                color: (isDark ? Colors.white : Colors.black).withOpacity(0.06),
                width: 0.5,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  // Row 1: search field (shrinks without overflow) + filter icon.
  Widget _buildSearchBar(bool isDark) {
    const muted = Color(0xFF8E8E93);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: _frosted(
        isDark: isDark,
        child: SizedBox(
          height: 46,
          child: Row(
            children: [
              const SizedBox(width: 12),
              const Icon(CupertinoIcons.search, color: muted, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) async {
                    setState(() {});
                    await _refreshVisibleJobMarkers(fit: true);
                  },
                  style: const TextStyle(fontSize: 16),
                  decoration: InputDecoration(
                    hintText: appLang.translate('search_hint'),
                    hintStyle: const TextStyle(color: muted, fontSize: 16),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  CupertinoIcons.slider_horizontal_3,
                  size: 21,
                  color: _isFilterOpen ? const Color(0xFF007AFF) : muted,
                ),
                onPressed: () =>
                    setState(() => _isFilterOpen = !_isFilterOpen),
              ),
              const SizedBox(width: 2),
            ],
          ),
        ),
      ),
    );
  }

  // Action row on its OWN line, below the search bar and above the category
  // chips: bell, add-job, the labeled sign-in/profile button (flexible, text
  // never clipped), and the settings gear pinned to the right edge.
  Widget _buildActionRow(bool isDark) {
    final iconColor =
        isDark ? const Color(0xFFE5E5EA) : const Color(0xFF3A3A3C);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: _frosted(
        isDark: isDark,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(CupertinoIcons.bell, color: iconColor),
                onPressed: () async {
                  if (!await _requireSignIn()) return;
                  if (!mounted) return;
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const NotificationsScreen()),
                  );
                  if (mounted) await _fetchMapJobs();
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(CupertinoIcons.plus_circle_fill,
                    color: Color(0xFF007AFF)),
                onPressed: () async {
                  try {
                    if (!context.mounted) return;
                    if (!await _requireSignIn()) return;
                    if (!context.mounted) return;
                    await Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const AddJobScreen()),
                    );
                    if (!mounted || !context.mounted) return;
                    await _fetchMapJobs();
                  } catch (error) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text(appLang.translateWithArgs(
                              'job_screen_open_failed',
                              {'message': '$error'}))),
                    );
                  }
                },
              ),
              const SizedBox(width: 4),
              // Labeled sign-in pill (guests) / profile icon (signed-in).
              Expanded(child: _buildAccountButton()),
              const SizedBox(width: 4),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: appLang.translate('settings_title'),
                icon: Icon(CupertinoIcons.gear, color: iconColor),
                onPressed: _showSettingsSheet,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Small bottom sheet with the theme toggle and language selector.
  void _showSettingsSheet() {
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: AnimatedBuilder(
            animation: Listenable.merge([themeService, appLang]),
            builder: (context, _) {
              final scheme = Theme.of(context).colorScheme;
              final isDark = themeService.isDarkMode;
              final groupBg = scheme.surfaceContainer;
              Widget row(IconData icon, Color tint, String title, Widget trailing) {
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: tint,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(icon, size: 18, color: Colors.white),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(title,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w500)),
                      ),
                      trailing,
                    ],
                  ),
                );
              }

              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                      child: Text(
                        appLang.translate('settings_title'),
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w700),
                      ),
                    ),
                    Container(
                      decoration: BoxDecoration(
                        color: groupBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          row(
                            CupertinoIcons.globe,
                            const Color(0xFF007AFF),
                            appLang.translate('ui_language'),
                            CupertinoSlidingSegmentedControl<String>(
                              groupValue: appLang.currentLanguage,
                              onValueChanged: (value) {
                                if (value == null) return;
                                appLang.changeLanguage(value);
                              },
                              children: {
                                for (final entry in kLanguageLabels.entries)
                                  entry.key: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    child: Text(entry.value,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600)),
                                  ),
                              },
                            ),
                          ),
                          Divider(
                              height: 1,
                              thickness: 0.5,
                              indent: 56,
                              color: scheme.outlineVariant),
                          row(
                            CupertinoIcons.moon_fill,
                            const Color(0xFF5E5CE6),
                            appLang.translate('auth_dark_mode'),
                            Switch.adaptive(
                              value: isDark,
                              onChanged: (_) => themeService.toggleTheme(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildFilterPanel(bool isDark) {
    final modes = <String, String>{
      'all': appLang.translate('all_modes'),
      'full_time': appLang.translate('full_time'),
      'part_time': appLang.translate('part_time'),
      'remote': appLang.translate('remote'),
    };
    const blue = Color(0xFF007AFF);
    final groupBg =
        isDark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7);
    final dividerColor =
        isDark ? const Color(0xFF48484A) : const Color(0xFFD1D1D6);
    final captionColor = isDark ? const Color(0xFF98989F) : const Color(0xFF8E8E93);

    Widget caption(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
          child: Text(
            text.toUpperCase(),
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
                color: captionColor),
          ),
        );

    Widget valueRow(String label, String value) => Row(
          children: [
            Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w500)),
            ),
            Text(value,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700, color: blue)),
          ],
        );

    Widget modeChip(String key, String label) {
      final selected = _selectedJobType == key;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () async {
          setState(() => _selectedJobType = key);
          await _refreshVisibleJobMarkers(fit: true);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? blue : groupBg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: selected
                  ? Colors.white
                  : (isDark ? Colors.white : const Color(0xFF1C1C1E)),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: _frosted(
        isDark: isDark,
        radius: 18,
        opacity: 0.96,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(appLang.translate('filter_title'),
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 18)),
                  ),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minSize: 32,
                    onPressed: _resetFilters,
                    child: Text(appLang.translate('reset'),
                        style: const TextStyle(
                            color: Color(0xFFFF3B30),
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
              // Radius + salary in one inset group, like iOS Settings.
              Container(
                decoration: BoxDecoration(
                  color: groupBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                child: Column(
                  children: [
                    valueRow(appLang.translate('search_radius'),
                        '${_radiusKm.round()} km'),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        overlayShape: SliderComponentShape.noOverlay,
                      ),
                      child: Slider.adaptive(
                        value: _radiusKm,
                        min: 1,
                        max: 30,
                        divisions: 29,
                        activeColor: blue,
                        onChanged: (value) async {
                          setState(() => _radiusKm = value);
                          await _refreshVisibleJobMarkers(fit: true);
                        },
                      ),
                    ),
                    Divider(height: 1, thickness: 0.5, color: dividerColor),
                    const SizedBox(height: 12),
                    valueRow(
                      appLang.translate('salary_range'),
                      '${_salaryRange.start.round()} - ${_salaryRange.end.round()} AZN',
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        overlayShape: SliderComponentShape.noOverlay,
                      ),
                      child: RangeSlider(
                        values: _salaryRange,
                        min: _salaryMin,
                        max: _salaryMax,
                        divisions: _salaryDivisions,
                        activeColor: blue,
                        onChanged: (values) async {
                          setState(() => _salaryRange = values);
                          await _refreshVisibleJobMarkers(fit: true);
                        },
                      ),
                    ),
                  ],
                ),
              ),
              caption(appLang.translate('job_type_label')),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in modes.entries)
                    modeChip(entry.key, entry.value),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: groupBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    const Icon(CupertinoIcons.checkmark_seal_fill,
                        size: 20, color: blue),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(appLang.translate('only_verified_jobs'),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w500)),
                    ),
                    Switch.adaptive(
                      value: _showOnlyVerified,
                      onChanged: (value) async {
                        setState(() => _showOnlyVerified = value);
                        await _refreshVisibleJobMarkers(fit: true);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryList(bool isDark) {
    final selected = _selectedCategory;
    final label = selected == null
        ? appLang.translate('ref_category_button')
        : selected.localizedName(appLang.currentLanguage);
    final fg = selected == null
        ? (isDark ? const Color(0xFFE5E5EA) : const Color(0xFF1C1C1E))
        : Colors.white;
    final pill = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            selected != null
                ? iconForCategory(selected)
                : CupertinoIcons.square_grid_2x2,
            size: 16,
            color: fg,
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: fg, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 4),
          Icon(CupertinoIcons.chevron_down, size: 12, color: fg),
        ],
      ),
    );
    return SizedBox(
      height: 46,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              final result = await showCategoryPicker(
                context,
                selectedId: selected?.id,
                allowAll: true,
              );
              if (result == null || !mounted) return;
              setState(() => _selectedCategory = result.value);
              await _refreshVisibleJobMarkers(fit: true);
            },
            child: selected == null
                ? _frosted(isDark: isDark, radius: 999, child: pill)
                : DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF007AFF),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: pill,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildMapActions(List<Map<String, dynamic>> jobs, bool isDark) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _MapActionButton(
          heroTag: 'satellite_toggle',
          icon: _currentMapType == MapType.normal
              ? CupertinoIcons.globe
              : CupertinoIcons.map,
          tooltip: _currentMapType == MapType.normal
              ? appLang.translate('satellite_mode')
              : appLang.translate('vector_mode'),
          onPressed: _toggleMapType,
          isActive: _currentMapType == MapType.satellite,
        ),
        const SizedBox(height: 12),
        _MapActionButton(
          heroTag: 'my_location',
          icon: CupertinoIcons.location_fill,
          tooltip: appLang.translate('my_location'),
          onPressed: _recenterMyLocation,
          isActive: false,
        ),
      ],
    );
  }

  void _resetFilters() {
    setState(() {
      _radiusKm = 30.0;
      _selectedJobType = 'all';
      _salaryRange = const RangeValues(_salaryMin, _salaryMax);
      _showOnlyVerified = false;
      _selectedCategory = null;
      _searchController.clear();
    });
    unawaited(_refreshVisibleJobMarkers(fit: true));
  }

  void _dismissJobDetailsOverlay() {
    _jobDetailOverlayEntry?.remove();
    _jobDetailOverlayEntry = null;
  }

  void _showJobDetailsBottomSheet(Map<String, dynamic> job,
      {bool isLoading = false}) {
    _dismissJobDetailsOverlay();

    final overlay = Overlay.of(context, rootOverlay: true);
    if (overlay == null) {
      debugPrint('Unable to show job overlay: no root overlay found.');
      return;
    }

    _jobDetailOverlayEntry = OverlayEntry(
      builder: (overlayContext) {
        final maxCardHeight = MediaQuery.of(overlayContext).size.height * 0.75;
        return Material(
          color: Colors.transparent,
          child: SafeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _dismissJobDetailsOverlay,
                    child: const SizedBox.expand(),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: maxCardHeight,
                        maxWidth: 560,
                      ),
                      child: FadeSlideIn(
                        offset: 48,
                        child: isLoading
                            ? _buildJobLoadingCard()
                            : SingleChildScrollView(
                                child: _buildJobDetailsCard(
                                  job,
                                  onClose: _dismissJobDetailsOverlay,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    overlay.insert(_jobDetailOverlayEntry!);
  }

  Widget _buildJobLoadingCard() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bone = dark ? const Color(0xFF1E293B) : const Color(0xFFE9EEF5);
    Widget line(double width, double height) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: bone,
            borderRadius: BorderRadius.circular(8),
          ),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(dark ? 0.5 : 0.16),
            blurRadius: 28,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: bone,
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [line(150, 16), const SizedBox(height: 8), line(90, 12)],
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(children: [
            line(80, 28),
            const SizedBox(width: 8),
            line(70, 28),
            const SizedBox(width: 8),
            line(90, 28),
          ]),
          const SizedBox(height: 16),
          line(double.infinity, 12),
          const SizedBox(height: 8),
          line(220, 12),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: line(double.infinity, 48)),
            const SizedBox(width: 10),
            Expanded(child: line(double.infinity, 48)),
          ]),
        ],
      ),
    );
  }

  Widget _buildJobDetailsCard(
    Map<String, dynamic> job, {
    required VoidCallback onClose,
  }) {
    final isVip = _jobIsVipActive(job);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF0F172A) : Colors.white;
    final tile = dark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final textMain = dark ? Colors.white : const Color(0xFF0F172A);
    final textSoft = dark ? const Color(0xFFCBD5E1) : const Color(0xFF334155);
    final textMuted = dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final accent = dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(28),
        border:
            isVip ? Border.all(color: const Color(0xFFFFC73C), width: 2) : null,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(dark ? 0.5 : 0.16),
            blurRadius: 28,
            offset: const Offset(0, -8),
          ),
          if (isVip)
            BoxShadow(
              color: const Color(0xFFFFC73C).withValues(alpha: 0.34),
              blurRadius: 18,
              spreadRadius: 1,
            ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Center(
                  child: SizedBox(
                    width: 38,
                    height: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: textMuted.withOpacity(0.5),
                        borderRadius: const BorderRadius.all(Radius.circular(2)),
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                onPressed: onClose,
                icon: Icon(Icons.close_rounded, color: textMuted),
                tooltip: 'Close',
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: tile,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(
                  _jobIcon(job),
                  color: accent,
                  size: 26,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _jobBusinessName(job),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: isVip
                                  ? (dark
                                      ? const Color(0xFFFFD466)
                                      : const Color(0xFFB7791F))
                                  : textMain,
                            ),
                          ),
                        ),
                        if (isVip)
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFC73C),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              'VIP',
                              style: TextStyle(
                                color: Color(0xFF111625),
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        if (_jobIsVerified(job))
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 5),
                            decoration: BoxDecoration(
                              color: const Color(0xFF16A34A).withOpacity(0.18),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                  color: const Color(0xFF22C55E)
                                      .withOpacity(0.35)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.verified_rounded,
                                    size: 13, color: Color(0xFF22C55E)),
                                const SizedBox(width: 4),
                                Text(
                                  'Aktiv Vakansiya',
                                  style: TextStyle(
                                    color: textMain,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _jobCategory(job),
                      style: TextStyle(
                        fontSize: 13,
                        color: accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _jobTag(_jobDistrict(job).isEmpty
                  ? _jobAddress(job)
                  : _jobDistrict(job)),
              _jobTag(_jobSchedule(job)),
              _jobTag(_jobSalaryString(job)),
              if (_jobResponseStatus(job).isNotEmpty)
                _jobTag(_jobResponseStatus(job)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Icon(CupertinoIcons.location, color: accent, size: 19),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _jobLocationSummary(job),
                  style: TextStyle(color: textSoft, fontSize: 13),
                ),
              ),
            ],
          ),
          if (_jobContactPerson(job).isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(CupertinoIcons.person,
                    color: textMuted, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    appLang.translateWithArgs(
                        'contact_person', {'name': _jobContactPerson(job)}),
                    style: TextStyle(color: textMuted, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Text(
            _jobText(job, 'description', appLang.translate('no_description')),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: textMuted, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => openWhatsApp(_jobPhoneWhatsapp(job)),
                  icon: const Icon(CupertinoIcons.chat_bubble_fill,
                      color: Colors.white, size: 17),
                  label: const Text('WhatsApp',
                      style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => makePhoneCall(_jobPhoneWhatsapp(job)),
                  icon: const Icon(CupertinoIcons.phone_fill,
                      color: Colors.white, size: 17),
                  label:
                      const Text('Call', style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF007AFF),
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_jobInstagram(job).isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _launchInstagram(_jobInstagram(job)),
                child: Container(
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF2D1B69), Color(0xFF7E22CE)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFFF472B6).withOpacity(0.7),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF7E22CE).withOpacity(0.22),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.camera_alt_rounded,
                          size: 17, color: Colors.white),
                      SizedBox(width: 8),
                      Text(
                        'Instagram',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: () => _reportJob(job),
                icon: const Icon(CupertinoIcons.flag, size: 18),
                label: Text(appLang.translate('report_job')),
              ),
              if (_jobEmployerId(job) != null &&
                  _jobEmployerId(job) !=
                      supabase.Supabase.instance.client.auth.currentUser?.id)
                TextButton.icon(
                  onPressed: () => _blockEmployer(job),
                  icon: const Icon(Icons.block_outlined, size: 18),
                  label: Text(appLang.translate('block_employer')),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _jobTag(String value) {
    final label = switch (value) {
      'full_time' ||
      'Tam iş günü' ||
      'Tam İş Qrafiki' =>
        appLang.translate('full_time'),
      'part_time' ||
      'Yarım iş günü' ||
      'Yarım İş Qrafiki' =>
        appLang.translate('part_time'),
      'remote' || 'Uzaqdan (Remote)' => appLang.translate('remote_work'),
      'Yeni' => appLang.translate('status_new'),
      _ => value,
    };
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1E293B) : const Color(0xFFEFF4FF),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: dark ? const Color(0xFFCBD5E1) : const Color(0xFF1E40AF),
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  void _showJobsListBottomSheet(List<Map<String, dynamic>> jobs, bool isDark) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      barrierColor: Colors.transparent,
      backgroundColor: Colors.transparent,
      showDragHandle: false,
      builder: (sheetContext) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.75,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                  child: Container(
                      width: 44,
                      height: 4,
                      decoration: BoxDecoration(
                          color: isDark ? Colors.grey[700] : Colors.grey[300],
                          borderRadius: BorderRadius.circular(2)))),
              const SizedBox(height: 16),
              Text('${appLang.translate('found_jobs')} (${jobs.length})',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : const Color(0xFF0F172A))),
              const SizedBox(height: 12),
              Expanded(
                child: jobs.isEmpty
                    ? Center(child: Text(appLang.translate('no_jobs_found')))
                    : ListView.builder(
                        itemCount: jobs.length,
                        itemBuilder: (context, index) {
                          final job = jobs[index];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            color: isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF8FAFC),
                            child: ListTile(
                              leading: Icon(_jobIcon(job),
                                  color: const Color(0xFF007AFF)),
                              title: Text(_jobText(job, 'title', 'Vakansiya'),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14)),
                              subtitle: Text(
                                  '${_jobText(job, 'company_name', 'Şirkət')} • ${_jobText(job, 'address', 'Bakı')}',
                                  style: const TextStyle(fontSize: 12)),
                              trailing: Text(_jobSalaryLabel(job),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF007AFF))),
                              onTap: () {
                                Navigator.pop(sheetContext);
                                _centerAndShowJob(job);
                              },
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MapActionButton extends StatelessWidget {
  final String heroTag;
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool isActive;

  const _MapActionButton({
    required this.heroTag,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    required this.isActive,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? const Color(0xFF1C1C1E) : Colors.white;
    final iconColor = isActive
        ? Colors.white
        : (dark ? const Color(0xFFE5E5EA) : const Color(0xFF3A3A3C));

    return SizedBox(
      width: 46,
      height: 46,
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(dark ? 0.4 : 0.14),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipOval(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: isActive
                        ? const Color(0xFF007AFF)
                        : base.withOpacity(0.84),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: iconColor, size: 22),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
