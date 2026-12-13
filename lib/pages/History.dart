import '../widgets/app_notification.dart';
import '../widgets/skeleton_widgets.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'package:open_filex/open_filex.dart';

import '../services/trip_service.dart';
import '../services/auth_service.dart';
import '../services/offline_trips.dart';
import '../services/time_format.dart';
import '../widgets/interaction_loading_overlay.dart';
import '../widgets/recorded_trip_route.dart';

typedef _TravelLeg = ({
  String number,
  String route,
  String scheduled,
  String departure,
  String arrival,
});

class _HistoryTrip {
  const _HistoryTrip({
    required this.id,
    required this.route,
    required this.date,
    required this.distance,
    required this.duration,
    required this.status,
    required this.vehicle,
    required this.purpose,
    required this.createdBy,
    required this.plannedDeparture,
    required this.plannedReturn,
    required this.passengers,
    required this.movements,
  });

  final String id;
  final String route;
  final String date;
  final String distance;
  final String duration;
  final String status;
  final String vehicle;
  final String purpose;
  final String createdBy;
  final String plannedDeparture;
  final String plannedReturn;
  final List<String> passengers;
  final List<_TravelLeg> movements;
}

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> with WidgetsBindingObserver {
  static const Color green = AppColors.primary;
  static const Color softGreen = AppColors.mint;
  static const Color textColor = AppColors.navy;
  static const Color borderColor = AppColors.border;
  static const Color lightBg = AppColors.background;

  static const List<String> _filters = [
    'All time',
    'This month',
    'Last 3 months',
  ];

  String _selectedFilter = 'All time';
  bool _isLoading = true;
  bool _isPageVisible = true;
  bool _isRefreshRunning = false;
  bool _isDialogOpen = false;
  final Set<String> _downloadingTripIds = {};
  List<_HistoryTrip> _trips = [];
  Timer? _refreshTimer;
  Timer? _searchDebounce;

  // Search and pagination state
  final _searchController = TextEditingController();
  String _searchQuery = '';
  int _currentPage = 1;
  int _lastPage = 1;
  int _totalRecords = 0;
  final int _perPage = 20;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadTrips();
    _refreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted || !_isPageVisible || _isDialogOpen || _isRefreshRunning) {
        return;
      }
      _loadTrips(background: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isPageVisible = true;
      if (!_isRefreshRunning) {
        _loadTrips(background: true);
      }
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _isPageVisible = false;
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _searchDebounce?.cancel();
    _searchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadTrips({bool background = false}) async {
    if (background) {
      if (_isRefreshRunning || !mounted || !_isPageVisible || _isDialogOpen) {
        return;
      }
      _isRefreshRunning = true;
    } else if (mounted) {
      setState(() => _isLoading = true);
    }

    try {
      final token = await AuthService.getToken();
      if (token == null) throw const AuthException('Please sign in again.');
      final rawTrips = await TripService.getMyTrips(
        status: 'completed',
        search: _searchQuery.isEmpty ? null : _searchQuery,
        page: _currentPage,
        perPage: _perPage,
      );
      if (await AuthService.getToken() != token) {
        throw const AuthException('The signed-in session changed.');
      }
      unawaited(
        OfflineTrips.instance.cacheCompletedTrips(rawTrips, token).catchError(
          (Object _) {
            // Secure storage errors should not hide the online trip history.
          },
        ),
      );
      final nextTrips = rawTrips.map(_tripFromApi).toList();

      // For now, set simple pagination values since backend returns list
      // TODO: Update when backend returns paginated response with metadata
      _totalRecords = nextTrips.length;
      _lastPage = 1;

      if (!mounted) return;
      if (!background || _hasTripsChanged(nextTrips)) {
        setState(() {
          _trips = nextTrips;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (background) return;
      if (!mounted) return;
      setState(() {
        _trips = [];
        _isLoading = false;
      });
    } finally {
      if (background) {
        _isRefreshRunning = false;
      }
    }
  }

  void _onSearchChanged(String value) {
    setState(() {
      _searchQuery = value;
      _currentPage = 1;
    });
    _loadTrips();
  }

  void _goToPage(int page) {
    if (page < 1 || page > _lastPage) return;
    setState(() => _currentPage = page);
    _loadTrips();
  }

  void _nextPage() {
    if (_currentPage < _lastPage) {
      _goToPage(_currentPage + 1);
    }
  }

  void _previousPage() {
    if (_currentPage > 1) {
      _goToPage(_currentPage - 1);
    }
  }

  bool _hasTripsChanged(List<_HistoryTrip> nextTrips) {
    if (_trips.length != nextTrips.length) return true;
    for (var i = 0; i < nextTrips.length; i++) {
      final current = _trips[i];
      final next = nextTrips[i];
      if (current.id != next.id ||
          current.route != next.route ||
          current.date != next.date ||
          current.distance != next.distance ||
          current.duration != next.duration ||
          current.status != next.status ||
          current.vehicle != next.vehicle ||
          current.purpose != next.purpose ||
          current.createdBy != next.createdBy ||
          current.plannedDeparture != next.plannedDeparture ||
          current.plannedReturn != next.plannedReturn ||
          !listEquals(current.passengers, next.passengers) ||
          !listEquals(current.movements, next.movements)) {
        return true;
      }
    }
    return false;
  }

  _HistoryTrip _tripFromApi(Map<String, dynamic> data) {
    final route = _route(data);
    final departure = PhilippineTime.parseInstant(data['scheduled_departure']);
    final vehicle = data['vehicle'] is Map ? data['vehicle'] as Map : const {};
    final vehicleName = _text(vehicle['name'] ?? data['vehicle_name']);
    final plate = _text(vehicle['plate_no'] ?? data['plate_no']);
    final movements = [
      for (final movement in _rows(data['movements']))
        (
          number: _text(movement['movement_no']),
          route: _route(movement),
          scheduled: _time(movement['scheduled_departure']),
          departure: _time(movement['actual_departure_at']),
          arrival: _time(movement['actual_arrival_at']),
        ),
    ];
    final outbound = movements.where((leg) => leg.number == '1').firstOrNull;
    final returning = movements.where((leg) => leg.number == '2').firstOrNull;
    final distance = _text(data['total_distance']);
    return _HistoryTrip(
      id: (data['id'] ?? '').toString(),
      route: route,
      date: departure == null
          ? '—'
          : _formatDate(departure.add(const Duration(hours: 8))),
      distance: distance.isEmpty ? '—' : '$distance km',
      duration: '—',
      status: 'Completed',
      vehicle: [
        if (vehicleName.isNotEmpty) vehicleName,
        if (plate.isNotEmpty) plate,
      ].join(' · '),
      purpose: _text(data['purpose']),
      createdBy: switch (data['source']) {
        'admin' => 'Admin',
        'driver' => 'Driver',
        _ => '',
      },
      plannedDeparture: outbound?.scheduled.isNotEmpty == true
          ? outbound!.scheduled
          : _time(data['scheduled_departure']),
      plannedReturn: returning?.scheduled.isNotEmpty == true
          ? returning!.scheduled
          : _time(data['return_scheduled_departure']),
      passengers: [
        for (final passenger in _rows(data['passengers']))
          if (_text(passenger['name']).isNotEmpty)
            [
              _text(passenger['name']),
              if (_text(passenger['designation']).isNotEmpty)
                _text(passenger['designation']),
            ].join(' · '),
      ],
      movements: movements,
    );
  }

  static Iterable<Map> _rows(Object? value) =>
      value is List ? value.whereType<Map>() : const [];

  static String _text(Object? value) => value?.toString().trim() ?? '';

  static String _route(Map data) {
    final origin = _text(data['origin']);
    final destination = _text(data['destination']);
    if (origin.isEmpty && destination.isEmpty) return 'Route not recorded';
    return '${origin.isEmpty ? 'Unknown origin' : origin} to ${destination.isEmpty ? 'Unknown destination' : destination}';
  }

  static String _time(Object? value) =>
      PhilippineTime.parseInstant(value) == null
      ? ''
      : PhilippineTime.format(value.toString(), separator: ' ');

  String _formatDate(DateTime date) =>
      '${_month(date.month)} ${date.day}, ${date.year}';

  String _month(int month) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return months[month - 1];
  }

  @override
  Widget build(BuildContext context) {
    final filteredTrips = _searchQuery.trim().isEmpty
        ? _trips
        : _trips.where((trip) {
            final query = _searchQuery.trim().toLowerCase();
            final route = trip.route.toLowerCase();
            final date = trip.date.toLowerCase();
            final distance = trip.distance.toLowerCase();
            final duration = trip.duration.toLowerCase();
            final status = trip.status.toLowerCase();

            return route.contains(query) ||
                date.contains(query) ||
                distance.contains(query) ||
                duration.contains(query) ||
                status.contains(query);
          }).toList();

    return Stack(
      fit: StackFit.expand,
      children: [
        Scaffold(
          backgroundColor: lightBg,
          appBar: AppBar(
            elevation: 0,
            backgroundColor: AppColors.glassFill,
            foregroundColor: AppColors.navy,
            surfaceTintColor: Colors.transparent,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.pop(context),
            ),
            title: Text(
              'Trip History ($_totalRecords)',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
            centerTitle: true,
          ),
          body: ShellAtmosphere(
            child: SafeArea(
              child: Column(
                children: [
                  _buildFilterRow(),
                  const SizedBox(height: 4),
                  _buildSearchBar(),
                  Expanded(
                    child: _isLoading
                        ? ListView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                            itemCount: 5,
                            itemBuilder: (context, index) =>
                                SkeletonWidgets.tripCard(),
                          )
                        : filteredTrips.isEmpty
                        ? _buildEmptyState()
                        : _buildTripList(),
                  ),
                  if (_lastPage > 1) _buildPaginationControls(),
                ],
              ),
            ),
          ),
        ),
        if (_downloadingTripIds.isNotEmpty)
          const InteractionLoadingOverlay(
            message: 'Downloading trip ticket...',
          ),
      ],
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
      child: TextField(
        controller: _searchController,
        onChanged: (value) {
          _searchDebounce?.cancel();
          _searchDebounce = Timer(const Duration(milliseconds: 500), () {
            _onSearchChanged(value);
          });
        },
        decoration: InputDecoration(
          hintText: 'Search trips...',
          hintStyle: const TextStyle(fontSize: 13, color: AppColors.mutedDark),
          filled: true,
          fillColor: AppColors.glassFill,
          prefixIcon: const Icon(
            Icons.search,
            color: AppColors.mutedDark,
            size: 20,
          ),
          suffixIcon: _searchQuery.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear, size: 18),
                  onPressed: () {
                    _searchDebounce?.cancel();
                    _searchController.clear();
                    _onSearchChanged('');
                  },
                  tooltip: 'Clear search',
                ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          enabledBorder: OutlineInputBorder(
            borderSide: const BorderSide(color: borderColor),
            borderRadius: BorderRadius.circular(12),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: const BorderSide(color: green, width: 1.5),
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        style: const TextStyle(fontSize: 14),
      ),
    );
  }

  Widget _buildPaginationControls() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        borderRadius: 12,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Page $_currentPage of $_lastPage',
              style: const TextStyle(fontSize: 12, color: AppColors.mutedDark),
            ),
            Row(
              children: [
                IconButton(
                  onPressed: _currentPage > 1 ? _previousPage : null,
                  icon: const Icon(Icons.chevron_left, size: 22),
                  tooltip: 'Previous page',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: _currentPage < _lastPage ? _nextPage : null,
                  icon: const Icon(Icons.chevron_right, size: 22),
                  tooltip: 'Next page',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterRow() {
    return GlassCard(
      padding: EdgeInsets.zero,
      borderRadius: 16,
      child: SizedBox(
        height: 68,
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          scrollDirection: Axis.horizontal,
          itemCount: _filters.length,
          separatorBuilder: (context, index) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final filter = _filters[index];
            final selected = filter == _selectedFilter;
            return FilterChip(
              label: Text(filter),
              selected: selected,
              showCheckmark: false,
              labelStyle: TextStyle(
                color: selected ? Colors.white : AppColors.mutedDark,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              backgroundColor: AppColors.glassFill,
              selectedColor: green,
              side: BorderSide(color: selected ? green : borderColor),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              onSelected: (value) {
                setState(() => _selectedFilter = filter);
                // TODO: Apply the selected date range when history filtering is connected.
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildTripList() {
    final filteredTrips = _searchQuery.trim().isEmpty
        ? _trips
        : _trips.where((trip) {
            final query = _searchQuery.trim().toLowerCase();
            final route = trip.route.toLowerCase();
            final date = trip.date.toLowerCase();
            final distance = trip.distance.toLowerCase();
            final duration = trip.duration.toLowerCase();
            final status = trip.status.toLowerCase();

            return route.contains(query) ||
                date.contains(query) ||
                distance.contains(query) ||
                duration.contains(query) ||
                status.contains(query);
          }).toList();

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      itemCount: filteredTrips.length,
      itemBuilder: (context, index) => _buildTripCard(filteredTrips[index]),
    );
  }

  Widget _buildTripCard(_HistoryTrip trip) {
    return GlassCard(
      padding: EdgeInsets.zero,
      borderRadius: 12,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _buildCompletedBadge(),
                const Icon(Icons.check_circle_outline, color: green),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              trip.route,
              style: const TextStyle(
                color: textColor,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1, color: borderColor),
            ),
            Row(
              children: [
                _buildTripDetail('Date', trip.date),
                _buildColumnDivider(),
                _buildTripDetail('Distance (km)', trip.distance),
                _buildColumnDivider(),
                _buildTripDetail('Duration', trip.duration),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _showTripDetails(trip),
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('View Details'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.black,
                      side: const BorderSide(color: green),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _downloadingTripIds.contains(trip.id)
                    ? null
                    : () => _downloadPdf(trip.id),
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('Download as PDF'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.black,
                  side: const BorderSide(color: green),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showTripDetails(_HistoryTrip trip) async {
    if (_isDialogOpen) return;
    _isDialogOpen = true;
    try {
      final driver = await AuthService.getName().onError((_, _) => null);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(
              title: const Text('Trip Details'),
              backgroundColor: Colors.white,
              foregroundColor: textColor,
            ),
            body: ShellAtmosphere(
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            trip.route,
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: _buildCompletedBadge(),
                          ),
                          const SizedBox(height: 16),
                          _detailSection('Trip information', [
                            _detail('Driver', _text(driver)),
                            _detail('Vehicle', trip.vehicle),
                            _detail('Created by', trip.createdBy),
                            _detail('Purpose', trip.purpose),
                          ]),
                          _detailSection('Passengers', [
                            if (trip.passengers.isEmpty)
                              const Text('None recorded'),
                            for (final passenger in trip.passengers)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(passenger),
                              ),
                          ]),
                          _detailSection('Planned schedule', [
                            _detail(
                              'Scheduled departure',
                              trip.plannedDeparture,
                            ),
                            _detail(
                              'Scheduled return departure',
                              trip.plannedReturn,
                            ),
                          ]),
                          _detailSection('Actual travel', [
                            _detail(
                              'Total distance',
                              trip.distance == '—' ? '' : trip.distance,
                            ),
                            if (trip.movements.isEmpty)
                              const Text('No travel times recorded.'),
                            for (final leg in trip.movements) ...[
                              const Divider(color: borderColor),
                              _detail(switch (leg.number) {
                                '1' => 'Outbound',
                                '2' => 'Return',
                                _ => 'Travel leg',
                              }, leg.route),
                              _detail('Actual departure', leg.departure),
                              _detail('Actual arrival', leg.arrival),
                            ],
                          ]),
                          _detailSection('Actual route', [
                            if (int.tryParse(trip.id) != null)
                              RecordedTripRoute(tripId: trip.id)
                            else
                              const Text('No recorded route available.'),
                          ]),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    } finally {
      _isDialogOpen = false;
    }
  }

  Widget _detailSection(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: borderColor),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppColors.primaryDark,
          ),
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.mutedDark),
        ),
        const SizedBox(height: 2),
        Text(value.isEmpty ? 'Not recorded' : value),
      ],
    ),
  );

  Future<void> _downloadPdf(String tripId) async {
    if (_downloadingTripIds.contains(tripId)) return;

    setState(() => _downloadingTripIds.add(tripId));

    try {
      final response = await TripService.getTripTicket(int.parse(tripId));
      final file = File('${Directory.systemTemp.path}/trip_ticket_$tripId.pdf');
      await file.writeAsBytes(response.bodyBytes, flush: true);
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done && mounted) {
        AppNotification.show(
          context,
          const SnackBar(
            content: Text('No PDF viewer is available on this phone.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        AppNotification.show(
          context,
          SnackBar(content: Text('Unable to download PDF: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _downloadingTripIds.remove(tripId));
      }
    }
  }

  Widget _buildCompletedBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF777777)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Text(
        'COMPLETED',
        style: TextStyle(
          color: Color(0xFF777777),
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildTripDetail(String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFF7C7C7C),
              fontSize: 10,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: textColor,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildColumnDivider() {
    return Container(
      width: 1,
      height: 34,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: borderColor,
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 88,
            height: 88,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: softGreen,
            ),
            child: const Icon(Icons.history_outlined, size: 44, color: green),
          ),
          const SizedBox(height: 16),
          const Text(
            'No completed trips yet',
            style: TextStyle(
              color: textColor,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
