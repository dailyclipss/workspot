import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/category.dart';
import '../models/district.dart';
import '../config/feature_flags.dart';
import '../services/app_language.dart';
import '../services/geocoding_service.dart';
import '../services/iap_service.dart';
import '../services/job_location_resolver.dart';
import '../services/reference_data_service.dart';
import '../widgets/reference_pickers.dart';
import '../utils/salary_utils.dart';
import '../core/services/location_service.dart';
import '../widgets/listing_payment_sheet.dart';
import '../widgets/location_pin_marker.dart';
import 'job_payment_screen.dart';
import 'location_picker_screen.dart';

typedef LatLng = gmaps.LatLng;

/// Muted dark Google Maps style used when the app is in dark mode.
const String _darkMapStyle = '''[
  {"elementType":"geometry","stylers":[{"color":"#1d2433"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#9aa7bd"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#1d2433"}]},
  {"featureType":"poi","stylers":[{"visibility":"off"}]},
  {"featureType":"transit","stylers":[{"visibility":"off"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#2c3650"}]},
  {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#3a4767"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#0e1626"}]},
  {"featureType":"landscape","elementType":"geometry","stylers":[{"color":"#192031"}]}
]''';

class AddJobScreen extends StatefulWidget {
  const AddJobScreen({super.key});

  @override
  State<AddJobScreen> createState() => _AddJobScreenState();
}

class _AddJobScreenState extends State<AddJobScreen> {
  static const LatLng _defaultLocation = LatLng(40.3800, 49.8450);

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  gmaps.GoogleMapController? _mapController;

  final TextEditingController _businessNameController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _contactPersonController = TextEditingController();
  final TextEditingController _instagramController = TextEditingController();
  final TextEditingController _salaryMinController = TextEditingController();
  final TextEditingController _salaryMaxController = TextEditingController();

  final ReferenceDataService _ref = ReferenceDataService.instance;

  final List<String> _schedules = const [
    'Tam iş günü',
    'Növbəli',
    'Sərbəst',
    'Tələbələr üçün',
  ];

  JobCategory? _selectedCategory;
  District? _selectedDistrict;
  bool _districtAuto = false;
  bool _districtManual = false;
  String? _selectedSchedule;
  bool _salaryByAgreement = false;
  bool _hasVacancy = true;
  bool _isVip = false;
  bool _isSubmitting = false;
  bool _isLocating = false;
  bool _hasExplicitLocation = false;
  LatLng _selectedLocation = _defaultLocation;
  Timer? _searchDebounce;
  List<AddressSuggestion> _suggestions = const [];
  bool _isSearchingAddress = false;
  bool _suppressAddressSearch = false;
  int _geocodeRequestId = 0;
  int _addressSearchRequestId = 0;
  gmaps.BitmapDescriptor? _pinIcon;

  @override
  void initState() {
    super.initState();
    LocationPinMarker.create().then((icon) {
      if (mounted && icon != null) setState(() => _pinIcon = icon);
    });
    appLang.addListener(_onLanguageChanged);
    _selectedSchedule = _schedules.first;
    _ref.addListener(_onLanguageChanged);
    _ref.load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    appLang.removeListener(_onLanguageChanged);
    _ref.removeListener(_onLanguageChanged);
    _businessNameController.dispose();
    _titleController.dispose();
    _addressController.dispose();
    _descriptionController.dispose();
    _phoneController.dispose();
    _contactPersonController.dispose();
    _instagramController.dispose();
    _salaryMinController.dispose();
    _salaryMaxController.dispose();
    super.dispose();
  }

  void _onLanguageChanged() {
    if (mounted) setState(() {});
  }

  void _onMapTap(LatLng point) {
    _searchDebounce?.cancel();
    _addressSearchRequestId++;
    setState(() {
      _selectedLocation = point;
      _applyDistrictGuess(point);
      _hasExplicitLocation = true;
      _suggestions = const [];
      _isSearchingAddress = false;
    });
    _mapController?.animateCamera(gmaps.CameraUpdate.newLatLng(point));
    _reverseGeocode(point);
  }

  void _onMapDrag(LatLng point) {
    _searchDebounce?.cancel();
    _addressSearchRequestId++;
    _geocodeRequestId++;
    setState(() {
      _selectedLocation = point;
      _applyDistrictGuess(point);
      _hasExplicitLocation = true;
      _suggestions = const [];
      _isSearchingAddress = false;
    });
  }

  void _onMapDragEnd(LatLng point) {
    _searchDebounce?.cancel();
    _addressSearchRequestId++;
    setState(() {
      _selectedLocation = point;
      _applyDistrictGuess(point);
      _hasExplicitLocation = true;
      _suggestions = const [];
      _isSearchingAddress = false;
    });
    _reverseGeocode(point);
  }

  Future<void> _openFullScreenPicker() async {
    final picked = await Navigator.of(context).push<LatLng>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => LocationPickerScreen(
          initial: _selectedLocation,
          darkStyle: _darkMapStyle,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _onMapTap(picked);
    _mapController
        ?.animateCamera(gmaps.CameraUpdate.newLatLngZoom(picked, 16.5));
  }

  Future<void> _goToMyLocation() async {
    if (_isLocating) return;
    setState(() => _isLocating = true);
    try {
      final point = await LocationService.getCurrentLocation();
      if (point == null) {
        throw StateError('GPS koordinatları əldə olunmadı.');
      }
      if (!mounted) return;
      _searchDebounce?.cancel();
      _addressSearchRequestId++;
      _geocodeRequestId++;
      setState(() {
        _selectedLocation = point;
        _applyDistrictGuess(point);
        _hasExplicitLocation = true;
        _suggestions = const [];
        _isSearchingAddress = false;
      });
      await _mapController?.animateCamera(
        gmaps.CameraUpdate.newLatLngZoom(point, 16.5),
      );
      _reverseGeocode(point);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(appLang
                .translateWithArgs('location_failed', {'message': '$error'}))),
      );
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _setAutoDistrict(District district) {
    if (_districtManual) return;
    _selectedDistrict = district;
    _districtAuto = true;
  }

  // Coarse central-Baku guess; replaced by the geocoder result when it arrives.
  void _applyDistrictGuess(LatLng point) {
    if (_districtManual) return;
    if (_selectedDistrict != null && !_districtAuto) return;
    final guess = _ref.districtFromLocation(point.latitude, point.longitude);
    if (guess != null) _setAutoDistrict(guess);
  }

  Future<void> _pickCategory() async {
    final result =
        await showCategoryPicker(context, selectedId: _selectedCategory?.id);
    if (result?.value != null && mounted) {
      setState(() => _selectedCategory = result!.value);
    }
  }

  Future<void> _pickDistrict() async {
    final result =
        await showDistrictPicker(context, selectedId: _selectedDistrict?.id);
    if (result != null && mounted) {
      setState(() {
        _selectedDistrict = result;
        _districtManual = true;
        _districtAuto = false;
      });
    }
  }

  Future<void> _reverseGeocode(LatLng point) async {
    final requestId = ++_geocodeRequestId;
    final result = await GeocodingService.reverse(
      point.latitude,
      point.longitude,
      lang: appLang.currentLanguage,
    );
    if (!mounted || requestId != _geocodeRequestId || result == null) return;
    _suppressAddressSearch = true;
    _addressController.text = result.displayName;
    _suppressAddressSearch = false;
    final matched = _ref.matchDistrict(result.district);
    setState(() {
      _isSearchingAddress = false;
      _suggestions = const [];
      if (matched != null) _setAutoDistrict(matched);
    });
  }

  void _onAddressChanged(String value) {
    if (_suppressAddressSearch) return;
    _searchDebounce?.cancel();
    final requestId = ++_addressSearchRequestId;
    if (value.trim().length < 3) {
      setState(() {
        _suggestions = const [];
        _isSearchingAddress = false;
      });
      return;
    }
    setState(() => _isSearchingAddress = true);
    _searchDebounce = Timer(const Duration(milliseconds: 450), () async {
      final results = await GeocodingService.search(value, lang: appLang.currentLanguage);
      if (!mounted ||
          requestId != _addressSearchRequestId ||
          _addressController.text != value) {
        return;
      }
      setState(() {
        _suggestions = results;
        _isSearchingAddress = false;
      });
    });
  }

  void _selectSuggestion(AddressSuggestion suggestion) {
    FocusManager.instance.primaryFocus?.unfocus();
    final point = LatLng(suggestion.latitude, suggestion.longitude);
    _addressSearchRequestId++;
    _geocodeRequestId++;
    _suppressAddressSearch = true;
    _addressController.text = suggestion.displayName;
    _suppressAddressSearch = false;
    final matched = _ref.matchDistrict(suggestion.district);
    setState(() {
      _selectedLocation = point;
      if (matched != null) {
        _setAutoDistrict(matched);
      } else {
        _applyDistrictGuess(point);
      }
      _hasExplicitLocation = true;
      _suggestions = const [];
    });
    _mapController?.animateCamera(gmaps.CameraUpdate.newLatLngZoom(point, 16.5));
  }

  Set<gmaps.Marker> get _locationMarkers => {
        gmaps.Marker(
          markerId: const gmaps.MarkerId('selected_job_location'),
          position: _selectedLocation,
          draggable: true,
          onDrag: _onMapDrag,
          onDragEnd: _onMapDragEnd,
          icon: _pinIcon ?? gmaps.BitmapDescriptor.defaultMarker,
          anchor: const Offset(0.5, 0.89),
        ),
      };

  SalaryRange _salaryRangeValue() {
    if (_salaryByAgreement) return SalaryRange.empty;
    return salaryFromInputs(_salaryMinController.text, _salaryMaxController.text);
  }

  String? _requiredValidator(String? value, String message) {
    if (value == null || value.trim().isEmpty) return message;
    return null;
  }

  String? _phoneValidator(String? value) {
    final digits = value?.replaceAll(RegExp(r'\D'), '') ?? '';
    if (digits.isEmpty) return appLang.translate('aj_phone_req');
    if (digits.length < 9) return appLang.translate('aj_phone_invalid');
    return null;
  }

  String? _salaryValidator(String? value) {
    if (_salaryByAgreement) return null;
    return validateSalaryInputs(
      _salaryMinController.text,
      _salaryMaxController.text,
      invalidMessage: appLang.translate('aj_salary_invalid'),
      orderMessage: appLang.translate('aj_salary_order'),
    );
  }

  Map<String, dynamic> _buildJobPayload() {
    final businessName = _businessNameController.text.trim().isEmpty
        ? 'Test Müəssisə'
        : _businessNameController.text.trim();
    final title = _titleController.text.trim().isEmpty ? 'Yeni Vakansiya' : _titleController.text.trim();
    final districtValue = _selectedDistrict?.nameAz ?? '';
    final latitude = _hasExplicitLocation ? _selectedLocation.latitude : null;
    final longitude = _hasExplicitLocation ? _selectedLocation.longitude : null;
    final resolvedLocation = JobLocationResolver.resolve(
      district: districtValue,
      address: _addressController.text.trim(),
      latitude: latitude,
      longitude: longitude,
    );

    return <String, dynamic>{
      'business_name': businessName,
      'title': title,
      'category': _selectedCategory?.nameAz ?? 'Xidmət',
      'category_id': _selectedCategory?.id,
      'district': districtValue,
      'district_id': _selectedDistrict?.id,
      'description': _descriptionController.text.trim(),
      ...salaryPayload(_salaryRangeValue()),
      'phone_whatsapp': _phoneController.text.trim(),
      'contact_person': _contactPersonController.text.trim(),
      'instagram': _instagramController.text.trim(),
      'address': _addressController.text.trim(),
      'address_text': _addressController.text.trim(),
      'latitude': resolvedLocation.latitude,
      'longitude': resolvedLocation.longitude,
      'has_vacancy': _hasVacancy,
      'is_vip': paidListingsEnabled && _isVip,
      'user_id': Supabase.instance.client.auth.currentUser?.id,
      'owner_id': Supabase.instance.client.auth.currentUser?.id,
      'created_by': Supabase.instance.client.auth.currentUser?.id,
      'ad_status': 'pending',
      'created_at': DateTime.now().toIso8601String(),
    };
  }

  String _extractInsertErrorMessage(Object error) {
    if (error is PostgrestException && error.message.trim().isNotEmpty) {
      return error.message.trim();
    }
    final raw = error.toString().trim();
    return raw.isEmpty ? 'Naməlum xəta' : raw;
  }

  bool _isSchemaColumnError(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('could not find the') && message.contains('column') ||
        message.contains('schema cache') ||
        message.contains('column "');
  }

  String? _extractMissingColumnKey(Object error) {
    final message = error.toString();
    final patterns = [
      RegExp(r"could not find the '([^']+)' column", caseSensitive: false),
      RegExp(r'column\s+"([^"]+)"', caseSensitive: false),
      RegExp(r"column\s+'([^']+)'", caseSensitive: false),
    ];

    for (final pattern in patterns) {
      final match = pattern.firstMatch(message);
      if (match != null) return match.group(1);
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> _insertJobWithFallback(Map<String, dynamic> payload) async {
    final jobs = Supabase.instance.client.from('jobs');
    final workingPayload = Map<String, dynamic>.from(payload);
    Object? lastError;

    for (var attempt = 0; attempt < 14; attempt++) {
      try {
        final result = await jobs.insert(workingPayload).select();
        return List<Map<String, dynamic>>.from(result);
      } catch (error) {
        lastError = error;
        if (!_isSchemaColumnError(error)) {
          rethrow;
        }

        final missingColumn = _extractMissingColumnKey(error);
        if (missingColumn == null) {
          continue;
        }

        if (workingPayload.containsKey(missingColumn)) {
          workingPayload.remove(missingColumn);
          if (missingColumn == 'district') {
            final districtValue = (payload['district']?.toString().trim().isNotEmpty ?? false)
                ? payload['district'].toString().trim()
                : (_selectedDistrict?.nameAz ?? '');
            final addressValue = _addressController.text.trim();
            workingPayload['address'] = addressValue.isEmpty ? 'Rayon: $districtValue' : '$addressValue | Rayon: $districtValue';
          }
          continue;
        }

      }
    }

    throw lastError ?? Exception('Job insert failed');
  }

  /// iOS only (behind [iapListingsEnabled]): the server decides whether the
  /// listing is free (first one) or needs a credit. When a credit is missing
  /// the user buys one through Apple IAP and the call is retried once.
  Future<void> _createListingViaRpc(Map<String, dynamic> jobData) async {
    final client = Supabase.instance.client;
    Future<void> call() => client.rpc(
          'create_listing',
          params: {'p_payload': jobData},
        );
    try {
      await call();
    } on PostgrestException catch (error) {
      if (!error.message.contains('payment_required')) rethrow;
      final userId = client.auth.currentUser?.id;
      if (userId == null) rethrow;
      if (!mounted) return;
      String? price;
      try {
        final products = await IapService.instance.loadProducts();
        for (final p in products) {
          if (p.id == kListingStandardProductId) price = p.price;
        }
      } catch (_) {}
      if (!mounted) return;
      final confirmed = await showListingPaymentSheet(context, price: price);
      if (!confirmed) {
        throw ListingNotSubmitted(appLang.translate('iap_cancelled'));
      }
      final result = await IapService.instance.buyListingCredit(userId);
      switch (result) {
        case IapResult.granted:
          break;
        case IapResult.cancelled:
          throw ListingNotSubmitted(appLang.translate('iap_cancelled'));
        case IapResult.pending:
          throw ListingNotSubmitted(appLang.translate('iap_pending'));
        case IapResult.unavailable:
          throw ListingNotSubmitted(appLang.translate('iap_unavailable'));
        case IapResult.failed:
          throw ListingNotSubmitted(appLang.translate('iap_not_completed'));
      }
      await call();
    }
  }

  Future<void> _submitJob() async {
    if (_selectedCategory == null || _selectedDistrict == null || _selectedSchedule == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(appLang.translate('aj_complete_all'))),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final jobData = _buildJobPayload();
      if (paidListingsEnabled) {
        final didPublish = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => JobPaymentScreen(
              jobDraft: jobData,
              preferPremium: _isVip,
              publishJob: (payload) async {
                final inserted = await _insertJobWithFallback(payload);
                return inserted.isEmpty
                    ? null
                    : inserted.first['id']?.toString();
              },
            ),
          ),
        );

        if (!mounted) return;
        if (didPublish == true) {
          Navigator.of(context).pop(true);
        }
      } else if (iapListingsEnabled) {
        await _createListingViaRpc(jobData);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(appLang.translate('aj_submitted_success'))),
        );
        Navigator.of(context).pop(true);
      } else {
        final inserted = await _insertJobWithFallback(jobData);
        if (inserted.isEmpty ||
            inserted.first['id']?.toString().isNotEmpty != true) {
          throw StateError(appLang.translate('pj_create_failed'));
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(appLang.translate('aj_submitted_success'))),
        );
        Navigator.of(context).pop(true);
      }
    } on ListingNotSubmitted catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } catch (error) {
      final errorMessage = error.toString().trim().isEmpty ? _extractInsertErrorMessage(error) : error.toString();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${appLang.translate('aj_error_prefix')}: $errorMessage')),
      );
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: Text(
          appLang.translate('add_vacancy'),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0.5,
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionCard(
                title: appLang.translate('aj_business_info'),
                icon: Icons.business_rounded,
                children: [
                  TextFormField(
                    controller: _businessNameController,
                    decoration: _fieldDecoration(appLang.translate('aj_business_name'), appLang.translate('aj_business_name_hint'), Icons.storefront_rounded),
                    validator: (value) => _requiredValidator(value, appLang.translate('aj_business_name_req')),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _titleController,
                    decoration: _fieldDecoration(appLang.translate('aj_title_label'), appLang.translate('aj_title_hint'), Icons.badge_rounded),
                    validator: (value) => _requiredValidator(value, appLang.translate('aj_title_req')),
                  ),
                  const SizedBox(height: 12),
                  FormField<JobCategory>(
                    validator: (_) => _selectedCategory == null
                        ? appLang.translate('aj_category_req')
                        : null,
                    builder: (state) => InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () async {
                        await _pickCategory();
                        state.didChange(_selectedCategory);
                      },
                      child: InputDecorator(
                        decoration: _fieldDecoration(
                          appLang.translate('aj_category'),
                          appLang.translate('aj_category_hint'),
                          Icons.category_rounded,
                        ).copyWith(
                          errorText: state.errorText,
                          suffixIcon: const Icon(Icons.arrow_drop_down),
                        ),
                        child: Text(
                          _selectedCategory?.localizedName(appLang.currentLanguage) ??
                              appLang.translate('ref_not_selected'),
                          style: TextStyle(
                            color: _selectedCategory == null
                                ? scheme.onSurfaceVariant
                                : scheme.onSurface,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FormField<District>(
                    validator: (_) => _selectedDistrict == null
                        ? appLang.translate('aj_district_req')
                        : null,
                    builder: (state) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () async {
                            await _pickDistrict();
                            state.didChange(_selectedDistrict);
                          },
                          child: InputDecorator(
                            decoration: _fieldDecoration(
                              appLang.translate('aj_district'),
                              appLang.translate('aj_district_hint'),
                              Icons.location_city_rounded,
                            ).copyWith(
                              errorText: state.errorText,
                              suffixIcon: const Icon(Icons.arrow_drop_down),
                            ),
                            child: Text(
                              _selectedDistrict?.localizedName(appLang.currentLanguage) ??
                                  appLang.translate('ref_district_pick_hint'),
                              style: TextStyle(
                                color: _selectedDistrict == null
                                    ? scheme.onSurfaceVariant
                                    : scheme.onSurface,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ),
                        if (_districtAuto && _selectedDistrict != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4, left: 12),
                            child: Text(
                              appLang.translate('ref_district_auto'),
                              style: TextStyle(
                                  fontSize: 12, color: scheme.primary),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _descriptionController,
                    maxLines: 5,
                    minLines: 3,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    decoration: _fieldDecoration(appLang.translate('aj_description'), appLang.translate('aj_description_hint'), Icons.description_outlined),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _sectionCard(
                title: appLang.translate('aj_contact_section'),
                icon: Icons.call_rounded,
                children: [
                  TextFormField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s\-()]')),
                      _AzerbaijanPhoneFormatter(),
                    ],
                    decoration: _fieldDecoration(appLang.translate('aj_phone'), '+994 XX XXX XX XX', Icons.phone_rounded),
                    validator: _phoneValidator,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _contactPersonController,
                    decoration: _fieldDecoration(appLang.translate('aj_contact_person'), appLang.translate('aj_contact_person_hint'), Icons.person_rounded),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _instagramController,
                    decoration: _fieldDecoration('Instagram', appLang.translate('aj_instagram_hint'), Icons.camera_alt_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _sectionCard(
                title: appLang.translate('aj_terms_section'),
                icon: Icons.badge_rounded,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _salaryMinController,
                          enabled: !_salaryByAgreement,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          maxLength: 6,
                          decoration: _fieldDecoration(appLang.translate('aj_salary_min'), appLang.translate('aj_salary_min_hint'), Icons.attach_money_rounded).copyWith(counterText: ''),
                          validator: _salaryValidator,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: _salaryMaxController,
                          enabled: !_salaryByAgreement,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          maxLength: 6,
                          decoration: _fieldDecoration(appLang.translate('aj_salary_max'), appLang.translate('aj_salary_max_hint'), Icons.attach_money_rounded).copyWith(counterText: ''),
                          validator: _salaryValidator,
                        ),
                      ),
                    ],
                  ),
                  CheckboxListTile(
                    value: _salaryByAgreement,
                    onChanged: (value) => setState(() => _salaryByAgreement = value ?? false),
                    title: Text(appLang.translate('aj_salary_agreement'), style: const TextStyle(fontSize: 12.5)),
                    subtitle: Text(appLang.translate('aj_salary_optional_note'), style: const TextStyle(fontSize: 11)),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _selectedSchedule,
                    dropdownColor: scheme.surface,
                    iconEnabledColor: scheme.onSurfaceVariant,
                    style: TextStyle(color: scheme.onSurface, fontSize: 15),
                    decoration: _fieldDecoration(appLang.translate('aj_schedule'), appLang.translate('aj_schedule_hint'), Icons.schedule_rounded),
                    items: [
                      for (var i = 0; i < _schedules.length; i++)
                        DropdownMenuItem<String>(
                          value: _schedules[i],
                          child: Text(appLang.translate('aj_sch_$i')),
                        ),
                    ],
                    onChanged: (value) => setState(() => _selectedSchedule = value),
                    validator: (value) => _requiredValidator(value, appLang.translate('aj_schedule_req')),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(appLang.translate('aj_has_vacancy'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(appLang.translate('aj_has_vacancy_sub')),
                    value: _hasVacancy,
                    onChanged: (value) => setState(() => _hasVacancy = value),
                  ),
                  if (paidListingsEnabled)
                    const Divider(height: 16),
                  if (paidListingsEnabled)
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(appLang.translate('aj_vip'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(appLang.translate('aj_vip_sub')),
                      activeColor: Colors.amber.shade700,
                      value: _isVip,
                      onChanged: (value) => setState(() => _isVip = value),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              _sectionCard(
                title: appLang.translate('location_section'),
                icon: Icons.map_rounded,
                children: [
                  TextFormField(
                    controller: _addressController,
                    maxLines: 2,
                    minLines: 1,
                    onChanged: _onAddressChanged,
                    decoration: _fieldDecoration(appLang.translate('address_search_label'), appLang.translate('address_search_hint'), Icons.search_rounded).copyWith(
                      suffixIcon: _isSearchingAddress
                          ? const Padding(
                              padding: EdgeInsets.all(14),
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : null,
                    ),
                    validator: (value) => _requiredValidator(value, appLang.translate('address_required')),
                  ),
                  if (_suggestions.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: scheme.outlineVariant),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 10, offset: const Offset(0, 4)),
                        ],
                      ),
                      child: Column(
                        children: [
                          for (final suggestion in _suggestions)
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.place_outlined, color: Color(0xFF2563EB)),
                              title: Text(
                                suggestion.displayName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13.5, color: scheme.onSurface),
                              ),
                              onTap: () => _selectSuggestion(suggestion),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  Container(
                    height: 300,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        gmaps.GoogleMap(
                          initialCameraPosition: const gmaps.CameraPosition(
                            target: _defaultLocation,
                            zoom: 13.8,
                          ),
                          style: Theme.of(context).brightness == Brightness.dark
                              ? _darkMapStyle
                              : null,
                          onMapCreated: (controller) {
                            _mapController = controller;
                          },
                          onTap: _onMapTap,
                          markers: _locationMarkers,
                          myLocationButtonEnabled: false,
                          zoomControlsEnabled: false,
                          mapToolbarEnabled: false,
                          compassEnabled: false,
                          // Let the map pan inside the scrolling form.
                          gestureRecognizers: {
                            Factory<OneSequenceGestureRecognizer>(
                              () => EagerGestureRecognizer(),
                            ),
                          },
                        ),
                        Positioned(
                          top: 10,
                          left: 10,
                          right: 10,
                          child: IgnorePointer(
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 7),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surface
                                      .withOpacity(0.92),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.touch_app_rounded,
                                        size: 15,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        appLang.translate('map_tap_hint'),
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 10,
                          bottom: 10,
                          child: Material(
                            color: Theme.of(context).colorScheme.surface,
                            shape: const CircleBorder(),
                            elevation: 3,
                            child: IconButton(
                              tooltip: appLang.translate('location_section'),
                              icon: const Icon(Icons.open_in_full_rounded),
                              onPressed: _openFullScreenPicker,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed: _isLocating ? null : _goToMyLocation,
                      icon: _isLocating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location_rounded, size: 18),
                      label: Text(appLang.translate('my_location_btn')),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF2563EB),
                        side: BorderSide(color: const Color(0xFF2563EB).withOpacity(0.4)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _submitJob,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.2),
                        )
                      : Text(
                          appLang.translate(
                            paidListingsEnabled
                                ? 'aj_submit'
                                : 'aj_submit_free',
                          ),
                          style: TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
        ),
      ),
    );
  }

  InputDecoration _fieldDecoration(String label, String hint, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: TextStyle(color: scheme.onSurfaceVariant),
      hintStyle: TextStyle(color: scheme.onSurfaceVariant),
      prefixIcon: Icon(icon, color: scheme.onSurfaceVariant),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.4),
      ),
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withOpacity(0.4),
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: Color(0x0F000000), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: const Color(0xFF2563EB), size: 19),
              ),
              const SizedBox(width: 10),
              Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: scheme.onSurface)),
            ],
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

class _AzerbaijanPhoneFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      return const TextEditingValue(
        text: '+994',
        selection: TextSelection.collapsed(offset: 4),
      );
    }

    String national = digits;
    if (national.startsWith('994')) national = national.substring(3);
    if (national.startsWith('0')) national = national.substring(1);
    if (national.length > 9) national = national.substring(0, 9);

    final buffer = StringBuffer('+994');
    if (national.isNotEmpty) {
      buffer.write(' ');
      final groups = <int>[2, 3, 2, 2];
      var index = 0;
      for (var i = 0; i < groups.length; i++) {
        if (index >= national.length) break;
        final end = min(index + groups[i], national.length);
        if (i > 0) buffer.write(' ');
        buffer.write(national.substring(index, end));
        index = end;
      }
    }

    final text = buffer.toString();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// The purchase flow ended without a listing; [message] is already localized.
class ListingNotSubmitted implements Exception {
  const ListingNotSubmitted(this.message);
  final String message;

  @override
  String toString() => message;
}
