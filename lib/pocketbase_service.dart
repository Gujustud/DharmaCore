import 'package:pocketbase/pocketbase.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'app_config.dart';
import 'http_client_factory.dart';
import 'material_size_parse.dart';
import 'models.dart';

class PocketBaseService {
  static const _authPrefsKey = 'pb_auth';

  static final PocketBaseService _instance = PocketBaseService._internal();
  static Future<void>? _initFuture;

  PocketBase? _pb;

  factory PocketBaseService() {
    return _instance;
  }

  PocketBaseService._internal();

  /// PocketBase client. Call [init] from [main] before first use.
  PocketBase get pb {
    final client = _pb;
    if (client == null) {
      throw StateError('PocketBaseService.init() must be awaited before use');
    }
    return client;
  }

  /// Loads persisted auth (survives hard refresh) then creates the client.
  static Future<void> get init {
    return _initFuture ??= _instance._doInit();
  }

  Future<void> _doInit() async {
    final prefs = await SharedPreferences.getInstance();
    final authStore = AsyncAuthStore(
      save: (String data) async {
        await prefs.setString(_authPrefsKey, data);
      },
      initial: prefs.getString(_authPrefsKey),
      clear: () async {
        await prefs.remove(_authPrefsKey);
      },
    );

    final baseUrl = AppConfig.pocketBaseUrl;
    _pb = PocketBase(
      baseUrl,
      authStore: authStore,
      httpClientFactory: baseUrl.startsWith('https')
          ? () => HttpClientFactory.getHttpClient()
          : null,
      reuseHTTPClient: true,
    );
  }

  // Save a new tool
  Future<void> createTool({
    required String toolName,
    required String category,
    String? subcategory,
    String? subSubcategory,
    String? modelNumber,
    double? diameterIn,
    double? diameterMm,
    int? flutes,
    double? fluteLength,
    double? cornerRad,
    double? neck,
  }) async {
    try {
      final record = await pb.collection('inventory').create(body: {
        'tool_name': toolName,
        'category': category,
        'subcategory': subcategory,
        'sub_subcategory': subSubcategory,
        'model_number': modelNumber,
        'diameter_in': diameterIn,
        'diameter_mm': diameterMm,
        'flutes': flutes,
        'flute_length': fluteLength,
        'corner_rad': cornerRad,
        'neck': neck,
      });
      print('Tool created: ${record.id}');
    } catch (e) {
      print('Error creating tool: $e');
      rethrow;
    }
  }

  // Get all tools
  Future<List<dynamic>> getTools() async {
    try {
      final records = await pb.collection('inventory').getFullList(
        expand: 'brand,supplier',
      );
      return records;
    } catch (e) {
      print('Error getting tools: $e');
      rethrow;
    }
  }

  Future<List<ManualBuyItem>> getManualBuyItems() async {
    try {
      final records = await pb.collection('buy_list_manual').getFullList(
        sort: 'description',
      );
      return records.map((r) => ManualBuyItem.fromRecord(r)).toList();
    } catch (e) {
      print('Error getting manual buy list items: $e');
      rethrow;
    }
  }

  Future<void> createManualBuyItem({
    required String description,
    int qty = 1,
    String? supplier,
    String? notes,
  }) async {
    await pb.collection('buy_list_manual').create(body: {
      'description': description,
      'qty': qty,
      'supplier': supplier,
      'notes': notes,
    });
  }

  Future<void> updateManualBuyItem({
    required String id,
    required String description,
    required int qty,
    String? supplier,
    String? notes,
  }) async {
    await pb.collection('buy_list_manual').update(id, body: {
      'description': description,
      'qty': qty,
      'supplier': supplier,
      'notes': notes,
    });
  }

  Future<void> deleteManualBuyItem(String id) async {
    await pb.collection('buy_list_manual').delete(id);
  }

  // Create a new location
  Future<void> createLocation({
    required String name,
    required String type,
    String? parentId,
  }) async {
    try {
      final record = await pb.collection('locations').create(body: {
        'name': name,
        'type': type,
        'parent': parentId,
      });
      print('Location created: ${record.id}');
    } catch (e) {
      print('Error creating location: $e');
      rethrow;
    }
  }

  // Get all locations
  Future<List<dynamic>> getLocations() async {
    try {
      final records = await pb.collection('locations').getFullList(
        sort: 'name',
      );
      return records;
    } catch (e) {
      print('Error getting locations: $e');
      rethrow;
    }
  }

  // Update a location
  Future<void> updateLocation({
    required String locationId,
    required String name,
    required String type,
    String? parentId,
  }) async {
    try {
      await pb.collection('locations').update(locationId, body: {
        'name': name,
        'type': type,
        if (parentId != null) 'parent': parentId,
      });
      print('Location updated: $locationId');
    } catch (e) {
      print('Error updating location: $e');
      rethrow;
    }
  }

  // Delete a location
  Future<void> deleteLocation(String locationId) async {
    try {
      await pb.collection('locations').delete(locationId);
      print('Location deleted: $locationId');
    } catch (e) {
      print('Error deleting location: $e');
      rethrow;
    }
  }

  // Get tool locations for a specific tool
  Future<List<dynamic>> getToolLocations(String toolId) async {
    try {
      final records = await pb.collection('tool_locations').getFullList(
        filter: 'tool = "$toolId"',
        expand: 'location',
      );
      return records;
    } catch (e) {
      print('Error getting tool locations: $e');
      rethrow;
    }
  }

  /// Get all tool_locations in one request (expanded location).
  Future<List<dynamic>> getAllToolLocations() async {
    try {
      final records = await pb.collection('tool_locations').getFullList(
        expand: 'location',
      );
      return records;
    } catch (e) {
      print('Error getting all tool locations: $e');
      rethrow;
    }
  }

  // Get tool locations at a specific location (includes 0-qty so "home bin" stays visible)
  Future<List<dynamic>> getToolLocationsAtLocation(String locationId) async {
    try {
      final records = await pb.collection('tool_locations').getFullList(
        filter: 'location = "$locationId"',
      );
      return records;
    } catch (e) {
      print('Error getting tool locations: $e');
      rethrow;
    }
  }

  /// Tool locations at [locationId] with tool expanded (includes 0-qty for "home bin").
  Future<List<dynamic>> getToolLocationsAtLocationWithTool(String locationId) async {
    try {
      final records = await pb.collection('tool_locations').getFullList(
        filter: 'location = "$locationId"',
        expand: 'tool',
      );
      return records;
    } catch (e) {
      print('Error getting tool locations at location: $e');
      rethrow;
    }
  }

  /// Removes all tool_location records at [locationId] so the location can be deleted.
  /// History (inventory_history) is unchanged; past moves may show "Unknown location".
  Future<void> deleteToolLocationsAtLocation(String locationId) async {
    try {
      final records = await pb.collection('tool_locations').getFullList(
        filter: 'location = "$locationId"',
      );
      for (final r in records) {
        await pb.collection('tool_locations').delete(r.id);
      }
    } catch (e) {
      print('Error deleting tool locations at location: $e');
      rethrow;
    }
  }

  // Get tool by ID
  Future<dynamic> getToolById(String toolId) async {
    try {
      final record = await pb.collection('inventory').getOne(
        toolId,
        expand: 'brand,supplier',
      );
      return record;
    } catch (e) {
      print('Error getting tool: $e');
      rethrow;
    }
  }

  // Move tool between locations
  Future<void> moveTool({
    required String toolId,
    required String fromLocationId,
    required String toLocationId,
    required int quantity,
  }) async {
    try {
      // Get current tool_location records
      final fromRecords = await pb.collection('tool_locations').getFullList(
        filter: 'tool = "$toolId" && location = "$fromLocationId"',
      );

      if (fromRecords.isEmpty) {
        throw Exception('Tool not found at source location');
      }

      final fromRecord = fromRecords.first;
      final currentQty = fromRecord.data['quantity'] as int;

      if (currentQty < quantity) {
        throw Exception('Not enough quantity at source location');
      }

      // Get destination quantity before transfer
      final destQtyBefore = await getCurrentQuantityAtLocation(
        toolId: toolId,
        locationId: toLocationId,
      );

      // Update source location (reduce quantity; keep record at 0 as "home" bin)
      final newSourceQty = currentQty - quantity;
      await pb.collection('tool_locations').update(
        fromRecord.id,
        body: {'quantity': newSourceQty},
      );

      // Update or create destination location
      final toRecords = await pb.collection('tool_locations').getFullList(
        filter: 'tool = "$toolId" && location = "$toLocationId"',
      );

      if (toRecords.isEmpty) {
        // Create new record
        await pb.collection('tool_locations').create(body: {
          'tool': toolId,
          'location': toLocationId,
          'quantity': quantity,
        });
      } else {
        // Update existing record
        final toRecord = toRecords.first;
        final existingQty = toRecord.data['quantity'] as int;
        await pb.collection('tool_locations').update(
          toRecord.id,
          body: {'quantity': existingQty + quantity},
        );
      }

      // Create OLD movement history record (keep for backwards compatibility)
      await pb.collection('movement_history').create(body: {
        'tool': toolId,
        'from_location': fromLocationId,
        'to_location': toLocationId,
        'quantity': quantity,
      });

      // NEW: Log to inventory_history (transfer_out from source)
      await logInventoryHistory(
        toolId: toolId,
        locationId: fromLocationId,
        action: 'transfer_out',
        quantity: quantity,
        quantityBefore: currentQty,
        quantityAfter: newSourceQty,
        relatedLocationId: toLocationId,
      );

      // NEW: Log to inventory_history (transfer_in at destination)
      await logInventoryHistory(
        toolId: toolId,
        locationId: toLocationId,
        action: 'transfer_in',
        quantity: quantity,
        quantityBefore: destQtyBefore,
        quantityAfter: destQtyBefore + quantity,
        relatedLocationId: fromLocationId,
      );

      print('Tool moved successfully');
    } catch (e) {
      print('Error moving tool: $e');
      rethrow;
    }
  }

  // Create tool_location record
  Future<void> createToolLocation({
    required String toolId,
    required String locationId,
    required int quantity,
  }) async {
    try {
      final record = await pb.collection('tool_locations').create(body: {
        'tool': toolId,
        'location': locationId,
        'quantity': quantity,
      });
      print('Tool location created: ${record.id}');
    } catch (e) {
      print('Error creating tool location: $e');
      rethrow;
    }
  }

  // Get location path (for display)
  String getLocationPath(String locationId, List<dynamic> allLocations) {
    dynamic location;
    try {
      location = allLocations.firstWhere(
        (loc) => loc.id == locationId,
      );
    } catch (e) {
      return 'Unknown';
    }
    
    final parts = <String>[];
    var current = location;
    
    while (current != null) {
      parts.insert(0, current.data['name']);
      final parentId = current.data['parent'];
      if (parentId == null || parentId == '') break;
      
      try {
        current = allLocations.firstWhere(
          (loc) => loc.id == parentId,
        );
      } catch (e) {
        break;
      }
    }
    
    return parts.join(' - ');
  }

  // Brand management
  Future<List<dynamic>> getBrands({String? categoryId}) async {
    try {
      List<dynamic> records;
      if (categoryId != null) {
        print('DEBUG getBrands: Filtering by categoryId = $categoryId');
        records = await pb.collection('brands').getFullList(sort: 'name');
        print('DEBUG getBrands: Loaded ${records.length} total brands');
        
        // Filter: show brands with no categories OR brands that include this category
        records = records.where((brand) {
          final categories = brand.data['categories'];
          final brandName = brand.data['name'];
          print('DEBUG getBrands: Brand "$brandName" has categories = $categories (type: ${categories?.runtimeType})');
          
          // If no categories assigned, show for all (backward compatible)
          if (categories == null || categories == '' || (categories is List && categories.isEmpty)) {
            print('DEBUG getBrands: Brand "$brandName" has no categories - showing for all');
            return true;
          }
          
          // Check if this category is in the list
          if (categories is List) {
            final matches = categories.any((c) {
              String? catId;
              if (c is String) {
                catId = c;
              } else if (c is Map && c['id'] != null) {
                catId = c['id'];
              } else {
                catId = c.toString();
              }
              return catId == categoryId;
            });
            print('DEBUG getBrands: Brand "$brandName" ${matches ? "MATCHES" : "does NOT match"} category $categoryId');
            return matches;
          }
          
          // Handle single value (shouldn't happen with multiple relation, but just in case)
          if (categories is Map && categories['id'] != null) {
            final matches = categories['id'] == categoryId;
            print('DEBUG getBrands: Brand "$brandName" (single value) ${matches ? "MATCHES" : "does NOT match"}');
            return matches;
          }
          
          final matches = categories.toString() == categoryId;
          print('DEBUG getBrands: Brand "$brandName" (string) ${matches ? "MATCHES" : "does NOT match"}');
          return matches;
        }).toList();
        
        print('DEBUG getBrands: After filtering, ${records.length} brands match category $categoryId');
      } else {
        records = await pb.collection('brands').getFullList(sort: 'name');
      }
      return records;
    } catch (e) {
      print('Error getting brands: $e');
      rethrow;
    }
  }

  Future<void> createBrand(
    String name, {
    List<String>? categoryIds,
    String? urlPattern,
    bool? scraperEnabled,
    String? scraperNotes,
    String? defaultSupplierId,
  }) async {
    try {
      final body = <String, dynamic>{'name': name};
      if (categoryIds != null && categoryIds.isNotEmpty) {
        body['categories'] = categoryIds;
      }
      if (defaultSupplierId != null && defaultSupplierId.isNotEmpty) {
        body['default_supplier'] = defaultSupplierId;
      }
      // Add scraping fields if provided
      if (urlPattern != null && urlPattern.isNotEmpty) {
        body['url_pattern'] = urlPattern;
      }
      if (scraperEnabled != null) {
        body['scraper_enabled'] = scraperEnabled;
      }
      if (scraperNotes != null && scraperNotes.isNotEmpty) {
        body['scraper_notes'] = scraperNotes;
      }
      await pb.collection('brands').create(body: body);
    } catch (e) {
      print('Error creating brand: $e');
      rethrow;
    }
  }

  Future<void> updateBrand(
    String id,
    String name, {
    List<String>? categoryIds,
    String? urlPattern,
    bool? scraperEnabled,
    String? scraperNotes,
    String? defaultSupplierId,
  }) async {
    try {
      final body = <String, dynamic>{'name': name};
      // Always set categories, even if empty (to clear existing ones)
      if (categoryIds != null) {
        body['categories'] = categoryIds;
      } else {
        // If null, set to empty array to clear all categories
        body['categories'] = [];
      }
      // Always set default_supplier (can be null/empty to clear)
      body['default_supplier'] =
          (defaultSupplierId != null && defaultSupplierId.isNotEmpty) ? defaultSupplierId : null;

      // Add scraping fields if provided
      if (urlPattern != null) {
        body['url_pattern'] = urlPattern;
      }
      if (scraperEnabled != null) {
        body['scraper_enabled'] = scraperEnabled;
      }
      if (scraperNotes != null) {
        body['scraper_notes'] = scraperNotes;
      }
      print('DEBUG updateBrand: Updating brand $id with categories: ${body['categories']} (type: ${body['categories'].runtimeType})');
      print('DEBUG updateBrand: Body being sent: $body');
      final result = await pb.collection('brands').update(id, body: body);
      print('DEBUG updateBrand: Successfully updated brand $id');
      print('DEBUG updateBrand: Result categories = ${result.data['categories']} (type: ${result.data['categories']?.runtimeType})');
    } catch (e) {
      print('Error updating brand: $e');
      rethrow;
    }
  }

  Future<void> deleteBrand(String id) async {
    try {
      await pb.collection('brands').delete(id);
    } catch (e) {
      print('Error deleting brand: $e');
      rethrow;
    }
  }

  // Supplier management
  Future<List<dynamic>> getSuppliers({String? categoryId}) async {
    try {
      List<dynamic> records;
      if (categoryId != null) {
        print('DEBUG getSuppliers: Filtering by categoryId = $categoryId');
        records = await pb.collection('suppliers').getFullList(sort: 'company_name');
        print('DEBUG getSuppliers: Loaded ${records.length} total suppliers');
        
        // Filter: show suppliers with no categories OR suppliers that include this category
        records = records.where((supplier) {
          final categories = supplier.data['categories'];
          final supplierName = supplier.data['company_name'];
          print('DEBUG getSuppliers: Supplier "$supplierName" has categories = $categories (type: ${categories?.runtimeType})');
          
          // If no categories assigned, show for all (backward compatible)
          if (categories == null || categories == '' || (categories is List && categories.isEmpty)) {
            print('DEBUG getSuppliers: Supplier "$supplierName" has no categories - showing for all');
            return true;
          }
          
          // Check if this category is in the list
          if (categories is List) {
            final matches = categories.any((c) {
              String? catId;
              if (c is String) {
                catId = c;
              } else if (c is Map && c['id'] != null) {
                catId = c['id'];
              } else {
                catId = c.toString();
              }
              return catId == categoryId;
            });
            print('DEBUG getSuppliers: Supplier "$supplierName" ${matches ? "MATCHES" : "does NOT match"} category $categoryId');
            return matches;
          }
          
          // Handle single value (shouldn't happen with multiple relation, but just in case)
          if (categories is Map && categories['id'] != null) {
            final matches = categories['id'] == categoryId;
            print('DEBUG getSuppliers: Supplier "$supplierName" (single value) ${matches ? "MATCHES" : "does NOT match"}');
            return matches;
          }
          
          final matches = categories.toString() == categoryId;
          print('DEBUG getSuppliers: Supplier "$supplierName" (string) ${matches ? "MATCHES" : "does NOT match"}');
          return matches;
        }).toList();
        
        print('DEBUG getSuppliers: After filtering, ${records.length} suppliers match category $categoryId');
      } else {
        records = await pb.collection('suppliers').getFullList(sort: 'company_name');
      }
      return records;
    } catch (e) {
      print('Error getting suppliers: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getCustomers() async {
    try {
      return await pb.collection('customers').getFullList(sort: 'company');
    } catch (e) {
      print('Error getting customers: $e');
      rethrow;
    }
  }

  Future<dynamic> getCustomer(String id) async {
    try {
      return await pb.collection('customers').getOne(id);
    } catch (e) {
      print('Error getting customer: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getJobsForCustomer(String customerId) async {
    try {
      return await pb.collection('jobs').getFullList(
        filter: 'customer = "$customerId"',
        sort: '-updated',
      );
    } catch (e) {
      print('Error getting jobs for customer: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getQuotesForCustomer(String customerId) async {
    try {
      return await pb.collection('quotes').getFullList(
        filter: 'customer = "$customerId"',
        sort: '-updated',
      );
    } catch (e) {
      print('Error getting quotes for customer: $e');
      rethrow;
    }
  }

  Future<void> createCustomer({
    required String company,
    String? name,
    String? address,
    String? email,
    String? phone,
    String? notes,
  }) async {
    try {
      await pb.collection('customers').create(body: {
        'company': company,
        'name': name,
        'address': address,
        'email': email,
        'phone': phone,
        'notes': notes,
      });
    } catch (e) {
      print('Error creating customer: $e');
      rethrow;
    }
  }

  Future<void> updateCustomer({
    required String id,
    required String company,
    String? name,
    String? address,
    String? email,
    String? phone,
    String? notes,
  }) async {
    try {
      await pb.collection('customers').update(id, body: {
        'company': company,
        'name': name,
        'address': address,
        'email': email,
        'phone': phone,
        'notes': notes,
      });
    } catch (e) {
      print('Error updating customer: $e');
      rethrow;
    }
  }

  Future<void> deleteCustomer(String id) async {
    try {
      await pb.collection('customers').delete(id);
    } catch (e) {
      print('Error deleting customer: $e');
      rethrow;
    }
  }

  // ============================================================================
  // CUSTOMER SHIP-TO SITES
  // ============================================================================

  Future<List<dynamic>> getCustomerShipTos(String customerId) async {
    try {
      return await pb.collection('customer_ship_tos').getFullList(
        filter: 'customer = "$customerId"',
        sort: '-is_default,label',
      );
    } catch (e) {
      print('Error getting customer ship-tos: $e');
      rethrow;
    }
  }

  Future<dynamic> getCustomerShipTo(String id) async {
    try {
      return await pb.collection('customer_ship_tos').getOne(id);
    } catch (e) {
      print('Error getting customer ship-to: $e');
      rethrow;
    }
  }

  Future<dynamic?> getDefaultCustomerShipTo(String customerId) async {
    try {
      final list = await pb.collection('customer_ship_tos').getFullList(
        filter: 'customer = "$customerId" && is_default = true',
        sort: 'label',
      );
      if (list.isNotEmpty) return list.first;
      final all = await getCustomerShipTos(customerId);
      return all.isEmpty ? null : all.first;
    } catch (e) {
      print('Error getting default ship-to: $e');
      return null;
    }
  }

  Future<dynamic> createCustomerShipTo(Map<String, dynamic> body) async {
    try {
      return await pb.collection('customer_ship_tos').create(body: body);
    } catch (e) {
      print('Error creating customer ship-to: $e');
      rethrow;
    }
  }

  Future<void> updateCustomerShipTo(String id, Map<String, dynamic> body) async {
    try {
      await pb.collection('customer_ship_tos').update(id, body: body);
    } catch (e) {
      print('Error updating customer ship-to: $e');
      rethrow;
    }
  }

  Future<void> deleteCustomerShipTo(String id) async {
    try {
      await pb.collection('customer_ship_tos').delete(id);
    } catch (e) {
      print('Error deleting customer ship-to: $e');
      rethrow;
    }
  }

  /// When [isDefault] is true, clear is_default on other sites for this customer.
  Future<void> setCustomerShipToDefault({
    required String customerId,
    required String shipToId,
  }) async {
    final sites = await getCustomerShipTos(customerId);
    for (final site in sites) {
      final id = site.id as String;
      final want = id == shipToId;
      final current = site.data['is_default'] == true;
      if (want != current) {
        await updateCustomerShipTo(id, {'is_default': want});
      }
    }
  }

  static const String _jobExpand =
      'quote,customer,ship_to,material_source_vendor,'
      'material_purchase_item,material_purchase_item.material,'
      'material_purchase_item.purchase,material_purchase_item.purchase.supplier';

  Future<List<dynamic>> getJobs() async {
    try {
      return await pb.collection('jobs').getFullList(
        sort: '-updated',
        expand: _jobExpand,
      );
    } catch (e) {
      print('Error getting jobs: $e');
      rethrow;
    }
  }

  /// Single job for detail view (same expands as list).
  Future<dynamic> getJob(String id) async {
    try {
      return await pb.collection('jobs').getOne(
        id,
        expand: _jobExpand,
      );
    } catch (e) {
      print('Error getting job: $e');
      rethrow;
    }
  }

  Future<dynamic> createJob(Map<String, dynamic> body) async {
    try {
      return await pb.collection('jobs').create(body: body);
    } catch (e) {
      print('Error creating job: $e');
      rethrow;
    }
  }

  Future<void> updateJob(String id, Map<String, dynamic> body) async {
    try {
      await pb.collection('jobs').update(id, body: body);
    } catch (e) {
      print('Error updating job: $e');
      rethrow;
    }
  }

  Future<void> deleteJob(String id) async {
    try {
      // job_line_items.job is required — PB blocks job delete while lines exist.
      final lines = await getJobLineItems(id);
      for (final line in lines) {
        await deleteJobLineItem(line.id as String);
      }
      await pb.collection('jobs').delete(id);
    } catch (e) {
      print('Error deleting job: $e');
      rethrow;
    }
  }

  // ============================================================================
  // JOB LINE ITEMS
  // ============================================================================

  Future<List<dynamic>> getJobLineItems(String jobId) async {
    try {
      return await pb.collection('job_line_items').getFullList(
        filter: 'job = "$jobId"',
        // Prefer sort_order only — older job_line_items rows may lack
        // system `created` until autodate migration runs (400 otherwise).
        sort: 'sort_order',
      );
    } catch (e) {
      print('Error getting job line items: $e');
      rethrow;
    }
  }

  Future<dynamic> createJobLineItem(Map<String, dynamic> body) async {
    try {
      return await pb.collection('job_line_items').create(body: body);
    } catch (e) {
      print('Error creating job line item: $e');
      rethrow;
    }
  }

  Future<void> updateJobLineItem(String id, Map<String, dynamic> body) async {
    try {
      await pb.collection('job_line_items').update(id, body: body);
    } catch (e) {
      print('Error updating job line item: $e');
      rethrow;
    }
  }

  Future<void> deleteJobLineItem(String id) async {
    try {
      await pb.collection('job_line_items').delete(id);
    } catch (e) {
      print('Error deleting job line item: $e');
      rethrow;
    }
  }

  /// Build the human-readable parts snapshot from structured job lines.
  static String partsDescriptionFromJobLines(List<Map<String, dynamic>> lines) {
    if (lines.isEmpty) return '';
    return lines.map((item) {
      final label = '${item['description'] ?? ''}'.trim();
      final name = label.isEmpty ? 'Unnamed Part' : label;
      final qty = item['quantity'] ?? 1;
      return '• $name (qty $qty)';
    }).join('\n');
  }

  /// Replace all job lines and sync `jobs.parts_description`.
  Future<void> replaceJobLineItems({
    required String jobId,
    required List<Map<String, dynamic>> lines,
  }) async {
    final existing = await getJobLineItems(jobId);
    final keepIds = lines
        .map((l) => l['id'])
        .whereType<String>()
        .toSet();
    for (final old in existing) {
      final id = old.id as String;
      if (!keepIds.contains(id)) {
        await deleteJobLineItem(id);
      }
    }
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final body = <String, dynamic>{
        'job': jobId,
        'description': '${line['description'] ?? ''}'.trim(),
        'quantity': line['quantity'] ?? 1,
        'sort_order': i,
        if (line['packed_quantity'] != null) 'packed_quantity': line['packed_quantity'],
        if (line['quote_line_item'] != null) 'quote_line_item': line['quote_line_item'],
      };
      final id = line['id'];
      if (id is String && id.isNotEmpty) {
        await updateJobLineItem(id, body);
      } else {
        final created = await createJobLineItem(body);
        lines[i]['id'] = created.id;
      }
    }
    await updateJob(jobId, {
      'parts_description': partsDescriptionFromJobLines(lines),
    });
  }

  /// Allocate next packing slip number (PS3000+) and persist counter.
  /// If [jobId] is set and the job already has a number, returns it unchanged.
  Future<String> allocatePackingSlipNumber({String? jobId}) async {
    if (jobId != null && jobId.isNotEmpty) {
      try {
        final job = await getJob(jobId);
        final existing = '${job.data['packing_slip_number'] ?? ''}'.trim();
        if (existing.isNotEmpty) return existing;
      } catch (_) {}
    }

    final settings = await getAppSettings();
    final settingsId = settings.id as String;
    var next = (settings.data['next_packing_slip_number'] as num?)?.toInt() ?? 3000;
    if (next < 3000) next = 3000;
    final assigned = 'PS$next';
    await pb.collection('app_settings').update(settingsId, body: {
      'next_packing_slip_number': next + 1,
    });
    if (jobId != null && jobId.isNotEmpty) {
      await updateJob(jobId, {'packing_slip_number': assigned});
    }
    return assigned;
  }

  Future<List<dynamic>> getQuotes() async {
    try {
      return await pb.collection('quotes').getFullList(
        sort: '-updated',
        expand: 'customer',
      );
    } catch (e) {
      print('Error getting quotes: $e');
      rethrow;
    }
  }

  Future<dynamic> getQuote(String id) async {
    try {
      return await pb.collection('quotes').getOne(
        id,
        expand: 'customer',
      );
    } catch (e) {
      print('Error getting quote: $e');
      rethrow;
    }
  }

  /// Lightweight rows for quotes list search by part number.
  Future<List<dynamic>> getAllQuoteLineItemsForSearch() async {
    try {
      return await pb.collection('quote_line_items').getFullList(
        fields: 'quote,part_number',
      );
    } catch (e) {
      print('Error getting quote line items for search: $e');
      return [];
    }
  }

  Future<List<dynamic>> getQuoteLineItems(String quoteId) async {
    try {
      try {
        return await pb.collection('quote_line_items').getFullList(
          filter: 'quote = "$quoteId"',
          sort: 'line_number',
          expand: 'material,material_vendor,subcontractor_1,subcontractor_2',
        );
      } catch (_) {
        // material relation may be missing until migration 1776900000 is applied.
        return await pb.collection('quote_line_items').getFullList(
          filter: 'quote = "$quoteId"',
          sort: 'line_number',
          expand: 'material_vendor,subcontractor_1,subcontractor_2',
        );
      }
    } catch (e) {
      print('Error getting quote line items: $e');
      rethrow;
    }
  }

  Future<dynamic?> getJobByQuoteId(String quoteId) async {
    try {
      final list = await pb.collection('jobs').getFullList(
        filter: 'quote = "$quoteId"',
      );
      return list.isEmpty ? null : list.first;
    } catch (e) {
      print('Error getting job by quote: $e');
      return null;
    }
  }

  Future<dynamic> createQuote(Map<String, dynamic> body) async {
    try {
      final payload = Map<String, dynamic>.from(body);
      // Every create path (new quote, copy quote, etc.) must stamp this.
      if ('${payload['quote_created_date'] ?? ''}'.trim().isEmpty) {
        payload['quote_created_date'] = DateTime.now().toIso8601String();
      }
      return await pb.collection('quotes').create(body: payload);
    } catch (e) {
      print('Error creating quote: $e');
      rethrow;
    }
  }

  Future<void> updateQuote(String id, Map<String, dynamic> body) async {
    try {
      await pb.collection('quotes').update(id, body: body);
    } catch (e) {
      print('Error updating quote: $e');
      rethrow;
    }
  }

  /// Fill empty [quote_created_date] from PocketBase system created (one-shot / repair).
  Future<int> backfillEmptyQuoteCreatedDates() async {
    try {
      final records = await pb.collection('quotes').getFullList();
      var updated = 0;
      for (final r in records) {
        final data = r.data as Map<String, dynamic>? ?? {};
        if ('${data['quote_created_date'] ?? ''}'.trim().isNotEmpty) continue;
        final created = '${r.created}'.trim();
        if (created.isEmpty) continue;
        await pb.collection('quotes').update(r.id as String, body: {
          'quote_created_date': created,
        });
        updated++;
      }
      return updated;
    } catch (e) {
      print('Error backfilling quote_created_date: $e');
      rethrow;
    }
  }

  /// Deletes a quote and its line items.
  ///
  /// Throws if a job still links to the quote — clear or delete that job first.
  Future<void> deleteQuote(String id) async {
    try {
      final linkedJob = await getJobByQuoteId(id);
      if (linkedJob != null) {
        final jn =
            (linkedJob.data['job_number'] ?? '').toString().trim();
        throw Exception(
          jn.isEmpty
              ? 'This quote is linked to a job. Remove the link or delete the job first.'
              : 'This quote is linked to job $jn. Remove the link or delete the job first.',
        );
      }
      final lines = await getQuoteLineItems(id);
      for (final line in lines) {
        await pb.collection('quote_line_items').delete(line.id as String);
      }
      await pb.collection('quotes').delete(id);
    } catch (e) {
      print('Error deleting quote: $e');
      rethrow;
    }
  }

  Future<dynamic> createQuoteLineItemRaw(Map<String, dynamic> body) async {
    try {
      return await pb.collection('quote_line_items').create(body: body);
    } catch (e) {
      print('Error creating quote line item: $e');
      rethrow;
    }
  }

  Future<void> updateQuoteLineItemRaw(String id, Map<String, dynamic> body) async {
    try {
      await pb.collection('quote_line_items').update(id, body: body);
    } catch (e) {
      print('Error updating quote line item: $e');
      rethrow;
    }
  }

  Future<void> createQuoteLineItem({
    required String quoteId,
    required String lineNumber,
    required double partQuantity,
    String? description,
    double? unitPrice,
    double? lineTotal,
  }) async {
    try {
      final unit = unitPrice ?? 0;
      final total = lineTotal ?? (partQuantity * unit);
      final body = <String, dynamic>{
        'quote': quoteId,
        'line_number': int.tryParse(lineNumber) ?? double.tryParse(lineNumber) ?? lineNumber,
        'part_quantity': partQuantity,
        'unit_price': unit,
        'line_total': total,
      };
      if (description != null && description.isNotEmpty) {
        body['description'] = description;
      }
      await pb.collection('quote_line_items').create(body: body);
    } catch (e) {
      print('Error creating quote line item: $e');
      rethrow;
    }
  }

  Future<void> updateQuoteLineItem({
    required String id,
    required String lineNumber,
    required double partQuantity,
    String? description,
    double? unitPrice,
    double? lineTotal,
  }) async {
    try {
      final unit = unitPrice ?? 0;
      final total = lineTotal ?? (partQuantity * unit);
      final body = <String, dynamic>{
        'line_number': int.tryParse(lineNumber) ?? double.tryParse(lineNumber) ?? lineNumber,
        'part_quantity': partQuantity,
        'unit_price': unit,
        'line_total': total,
        'description': description,
      };
      await pb.collection('quote_line_items').update(id, body: body);
    } catch (e) {
      print('Error updating quote line item: $e');
      rethrow;
    }
  }

  Future<void> deleteQuoteLineItem(String id) async {
    try {
      await pb.collection('quote_line_items').delete(id);
    } catch (e) {
      print('Error deleting quote line item: $e');
      rethrow;
    }
  }

  Future<void> createSupplier({
    required String companyName,
    String? address,
    String? tel,
    String? website,
    String? contact,
    String? directTel,
    String? email,
    String? notes,
    List<String>? categoryIds,
  }) async {
    try {
      final body = <String, dynamic>{
        'company_name': companyName,
        'address': address,
        'tel': tel,
        'website': website,
        'contact': contact,
        'direct_tel': directTel,
        'email': email,
        'notes': notes,
      };
      if (categoryIds != null && categoryIds.isNotEmpty) {
        body['categories'] = categoryIds;
      }
      await pb.collection('suppliers').create(body: body);
    } catch (e) {
      print('Error creating supplier: $e');
      rethrow;
    }
  }

  Future<void> updateSupplier({
    required String id,
    required String companyName,
    String? address,
    String? tel,
    String? website,
    String? contact,
    String? directTel,
    String? email,
    String? notes,
    List<String>? categoryIds,
  }) async {
    try {
      final body = <String, dynamic>{
        'company_name': companyName,
        'address': address,
        'tel': tel,
        'website': website,
        'contact': contact,
        'direct_tel': directTel,
        'email': email,
        'notes': notes,
      };
      // Always set categories, even if empty (to clear existing ones)
      if (categoryIds != null) {
        body['categories'] = categoryIds;
      } else {
        // If null, set to empty array to clear all categories
        body['categories'] = [];
      }
      print('DEBUG updateSupplier: Updating supplier $id with categories: ${body['categories']}');
      await pb.collection('suppliers').update(id, body: body);
      print('DEBUG updateSupplier: Successfully updated supplier $id');
    } catch (e) {
      print('Error updating supplier: $e');
      rethrow;
    }
  }

  Future<void> deleteSupplier(String id) async {
    try {
      await pb.collection('suppliers').delete(id);
    } catch (e) {
      print('Error deleting supplier: $e');
      rethrow;
    }
  }

  // ============================================================================
  // CATEGORY MANAGEMENT
  // ============================================================================

  // Get all categories (sorted by sort_order)
  Future<List<dynamic>> getCategories() async {
    try {
      final records = await pb.collection('categories').getFullList(
        sort: 'sort_order,name',
      );
      return records;
    } catch (e) {
      print('Error getting categories: $e');
      rethrow;
    }
  }

  /// Category name used to tag material vendors (quote Buy supplier list).
  static const materialsCategoryName = 'Materials';

  /// Find or create the **Materials** supplier category; returns its id.
  ///
  /// Quote Buy material-supplier pickers call [getSuppliers] with this id.
  /// Untagged suppliers still show for all (backward compatible).
  Future<String?> ensureMaterialsCategoryId() async {
    try {
      final cats = await getCategories();
      for (final c in cats) {
        final name = '${c.data['name'] ?? ''}'.trim();
        if (name.toLowerCase() == materialsCategoryName.toLowerCase()) {
          return c.id as String;
        }
      }
      var maxOrder = 0;
      for (final c in cats) {
        final o = c.data['sort_order'];
        final n = o is num ? o.toInt() : int.tryParse('$o') ?? 0;
        if (n > maxOrder) maxOrder = n;
      }
      await createCategory(
        name: materialsCategoryName,
        sortOrder: maxOrder + 1,
      );
      final again = await getCategories();
      for (final c in again) {
        final name = '${c.data['name'] ?? ''}'.trim();
        if (name.toLowerCase() == materialsCategoryName.toLowerCase()) {
          return c.id as String;
        }
      }
      return null;
    } catch (e) {
      print('Error ensureMaterialsCategoryId: $e');
      return null;
    }
  }

  // Create a new category
  Future<void> createCategory({
    required String name,
    required int sortOrder,
  }) async {
    try {
      await pb.collection('categories').create(body: {
        'name': name,
        'sort_order': sortOrder,
      });
      print('Category created: $name');
    } catch (e) {
      print('Error creating category: $e');
      rethrow;
    }
  }

  // Update a category
  Future<void> updateCategory({
    required String categoryId,
    required String name,
    required int sortOrder,
  }) async {
    try {
      await pb.collection('categories').update(categoryId, body: {
        'name': name,
        'sort_order': sortOrder,
      });
      print('Category updated: $categoryId');
    } catch (e) {
      print('Error updating category: $e');
      rethrow;
    }
  }

  // Delete a category
  Future<void> deleteCategory(String categoryId) async {
    try {
      await pb.collection('categories').delete(categoryId);
      print('Category deleted: $categoryId');
    } catch (e) {
      print('Error deleting category: $e');
      rethrow;
    }
  }

  // Check if category has inventory items
  Future<int> getCategoryInventoryCount(String categoryName) async {
    try {
      final records = await pb.collection('inventory').getFullList(
        filter: 'category = "$categoryName"',
      );
      return records.length;
    } catch (e) {
      print('Error checking category inventory: $e');
      return 0;
    }
  }

  // ============================================================================
  // APP SETTINGS MANAGEMENT
  // ============================================================================

  // --- Users admin (requires users.is_admin) ---

  Future<List<RecordModel>> listUsers() async {
    final records = await pb.collection('users').getFullList(
      sort: 'email',
    );
    return records.cast<RecordModel>();
  }

  Future<RecordModel> createUserAccount({
    required String email,
    required String password,
    String? name,
    String role = 'full',
    bool wikiOwner = false,
    bool wikiReadonly = false,
    Map<String, bool>? sectionFlags,
  }) async {
    final body = <String, dynamic>{
      'email': email.trim(),
      'password': password,
      'passwordConfirm': password,
      'emailVisibility': true,
      'role': role,
      'wiki_owner': wikiOwner,
      'wiki_readonly': wikiReadonly,
      'is_admin': false,
    };
    final n = name?.trim();
    if (n != null && n.isNotEmpty) body['name'] = n;
    if (sectionFlags != null) {
      for (final e in sectionFlags.entries) {
        body[e.key] = e.value;
      }
    } else {
      body['nav_sections_configured'] = false;
    }
    return await pb.collection('users').create(body: body);
  }

  Future<RecordModel> updateUserAccount({
    required String userId,
    String? email,
    String? name,
    String? role,
    String? password,
    bool? wikiOwner,
    bool? wikiReadonly,
    bool? isAdmin,
    Map<String, bool>? sectionFlags,
  }) async {
    final body = <String, dynamic>{};
    if (email != null && email.trim().isNotEmpty) {
      body['email'] = email.trim();
    }
    if (name != null) body['name'] = name.trim();
    if (role != null) body['role'] = role;
    if (wikiOwner != null) body['wiki_owner'] = wikiOwner;
    if (wikiReadonly != null) body['wiki_readonly'] = wikiReadonly;
    if (isAdmin != null) body['is_admin'] = isAdmin;
    if (password != null && password.isNotEmpty) {
      body['password'] = password;
      body['passwordConfirm'] = password;
    }
    // So other admins can see this account's email in Settings → Users.
    body['emailVisibility'] = true;
    if (sectionFlags != null) {
      for (final e in sectionFlags.entries) {
        body[e.key] = e.value;
      }
    }
    return await pb.collection('users').update(userId, body: body);
  }

  Future<void> deleteUserAccount(String userId) async {
    await pb.collection('users').delete(userId);
  }

  // Get app settings (creates default if doesn't exist)
  Future<dynamic> getAppSettings() async {
    try {
      // Try to get the first settings record
      try {
        final settings = await pb.collection('app_settings').getFirstListItem('');
        return settings;
      } catch (e) {
        // No settings found, create default
        final defaultSettings = await pb.collection('app_settings').create(body: {
          'show_all_inventory_in_menu': true,
          'keep_drawer_open': false,
          'next_packing_slip_number': 3000,
          'next_purchase_order_number': 1001,
        });
        return defaultSettings;
      }
    } catch (e) {
      print('Error getting app settings: $e');
      rethrow;
    }
  }

  // Update app settings
  Future<void> updateAppSettings({
    required String settingsId,
    required bool showAllInventoryInMenu,
    String? subcategoryDisplayMode,
    bool? showToolDetailsInList, // NEW
    bool? useCategoryButtons, // NEW
    bool? enableToolImport, // NEW - for tool import feature
    bool? keepDrawerOpen, // NEW - keep side menu open on desktop
  }) async {
    try {
      final Map<String, dynamic> body = {
        'show_all_inventory_in_menu': showAllInventoryInMenu,
      };

      if (subcategoryDisplayMode != null) {
        body['subcategory_display_mode'] = subcategoryDisplayMode;
      }
      
      if (showToolDetailsInList != null) {
        body['show_tool_details_in_list'] = showToolDetailsInList;
      }
      
      if (useCategoryButtons != null) {
        body['use_category_buttons'] = useCategoryButtons;
      }
      
      // NEW: Add tool import setting
      if (enableToolImport != null) {
        body['enable_tool_import'] = enableToolImport;
      }

      // NEW: Keep drawer open on desktop
      if (keepDrawerOpen != null) {
        body['keep_drawer_open'] = keepDrawerOpen;
      }

      await pb.collection('app_settings').update(settingsId, body: body);
      print('App settings updated');
    } catch (e) {
      print('Error updating app settings: $e');
      rethrow;
    }
  }

  // ============================================================================
  // SHOP ERP SETTINGS (`settings` collection — quote defaults)
  // ============================================================================

  Future<dynamic> getShopSettings() async {
    try {
      try {
        return await pb.collection('settings').getFirstListItem('');
      } catch (_) {
        return await pb.collection('settings').create(
          body: _defaultShopSettingsBodyForCreate(),
        );
      }
    } catch (e) {
      print('Error getting shop settings: $e');
      rethrow;
    }
  }

  Map<String, dynamic> _defaultShopSettingsBodyForCreate() => {
        'default_shipping_markup_percent': 30,
        'default_final_markup_percent': 0,
        'default_hourly_rate_programming': 350,
        'default_hourly_rate_setup': 350,
        'default_hourly_rate_first_run': 350,
        'default_hourly_rate_production': 269,
        'exchange_rate_usd_to_cad': 1.3,
        'exchange_rate_auto_update': false,
        'auto_logout_minutes': 0,
        'email_ingest_enabled': false,
        'email_ingest_poll_minutes': 30,
      };

  Future<void> updateShopSettings(String id, Map<String, dynamic> body) async {
    try {
      await pb.collection('settings').update(id, body: body);
    } catch (e) {
      print('Error updating shop settings: $e');
      rethrow;
    }
  }

  // ============================================================================
  // EMAIL PURCHASE INGEST (drafts / vendors)
  // ============================================================================

  Future<List<dynamic>> getPendingPurchaseDrafts() async {
    try {
      // Avoid sort '-created' — live shop PB has returned 400 on that before.
      return await pb.collection('purchase_drafts').getFullList(
        filter: 'status = "pending"',
        sort: '-purchase_date',
        expand: 'supplier,email_ingest_vendor',
      );
    } catch (e) {
      print('Error getting purchase drafts (with expand): $e');
      // Retry without expand so the review queue still shows.
      try {
        return await pb.collection('purchase_drafts').getFullList(
          filter: 'status = "pending"',
          sort: '-purchase_date',
        );
      } catch (e2) {
        print('Error getting purchase drafts: $e2');
        rethrow;
      }
    }
  }

  Future<dynamic> getPurchaseDraft(String id) async {
    try {
      return await pb.collection('purchase_drafts').getOne(
        id,
        expand: 'supplier,email_ingest_vendor,email_ingest_vendor.supplier',
      );
    } catch (e) {
      print('Error getting purchase draft: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getPurchaseDraftLines(String draftId) async {
    try {
      // Live shop PB 400s on multi-field sorts that include `created`.
      return await pb.collection('purchase_draft_lines').getFullList(
        filter: 'draft = "$draftId"',
        sort: 'sort_order',
        expand: 'matched_material,matched_tool,material_proposal',
      );
    } catch (e) {
      print('Error getting purchase draft lines (with expand): $e');
      try {
        return await pb.collection('purchase_draft_lines').getFullList(
          filter: 'draft = "$draftId"',
          sort: 'sort_order',
        );
      } catch (e2) {
        print('Error getting purchase draft lines: $e2');
        rethrow;
      }
    }
  }

  Future<void> updatePurchaseDraft(
    String id,
    Map<String, dynamic> body,
  ) async {
    try {
      await pb.collection('purchase_drafts').update(id, body: body);
    } catch (e) {
      print('Error updating purchase draft: $e');
      rethrow;
    }
  }

  Future<void> updatePurchaseDraftLine(
    String id,
    Map<String, dynamic> body,
  ) async {
    try {
      await pb.collection('purchase_draft_lines').update(id, body: body);
    } catch (e) {
      print('Error updating purchase draft line: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getEmailIngestVendors() async {
    try {
      return await pb.collection('email_ingest_vendors').getFullList(
        sort: 'name',
        expand: 'supplier',
      );
    } catch (e) {
      print('Error getting email ingest vendors: $e');
      rethrow;
    }
  }

  Future<void> updateEmailIngestVendor(
    String id,
    Map<String, dynamic> body,
  ) async {
    try {
      await pb.collection('email_ingest_vendors').update(id, body: body);
    } catch (e) {
      print('Error updating email ingest vendor: $e');
      rethrow;
    }
  }

  Future<dynamic> createEmailIngestVendor(Map<String, dynamic> body) async {
    try {
      return await pb.collection('email_ingest_vendors').create(body: body);
    } catch (e) {
      print('Error creating email ingest vendor: $e');
      rethrow;
    }
  }

  Future<dynamic> getMaterialProposal(String id) async {
    try {
      return await pb.collection('material_proposals').getOne(id);
    } catch (e) {
      print('Error getting material proposal: $e');
      rethrow;
    }
  }

  Future<void> updateMaterialProposal(
    String id,
    Map<String, dynamic> body,
  ) async {
    try {
      await pb.collection('material_proposals').update(id, body: body);
    } catch (e) {
      print('Error updating material proposal: $e');
      rethrow;
    }
  }

  /// Approve a pending draft into a real purchase (+ items). Returns purchase id.
  Future<String> approvePurchaseDraft(String draftId) async {
    final draftRec = await getPurchaseDraft(draftId);
    final draft = PurchaseDraft.fromRecord(draftRec);
    if (draft.status != 'pending') {
      throw StateError('Draft is not pending');
    }

    final lineRecs = await getPurchaseDraftLines(draftId);
    final lines = lineRecs.map(PurchaseDraftLine.fromRecord).toList();

    // Tool item lines must be matched in review (user adds new tools manually first).
    for (final line in lines) {
      if (line.lineType != 'item') continue;
      if (line.matchedToolId == null || line.matchedToolId!.isEmpty) {
        throw StateError(
          'Match all tools before approving '
          '(${line.partNumber ?? line.description ?? line.id}). '
          'Add the tool in inventory first if it is new, then pick it here.',
        );
      }
    }

    // Resolve material proposals → create catalog rows when needed.
    for (final line in lines) {
      if (line.lineType != 'material') continue;
      if (line.matchedMaterialId != null && line.matchedMaterialId!.isNotEmpty) {
        continue;
      }
      if (line.materialProposalId == null || line.materialProposalId!.isEmpty) {
        continue;
      }
      final prop = await getMaterialProposal(line.materialProposalId!);
      final pdata = prop.data as Map<String, dynamic>? ?? {};
      if (pdata['status'] == 'approved' &&
          pdata['created_material'] != null &&
          pdata['created_material'].toString().isNotEmpty) {
        await updatePurchaseDraftLine(line.id, {
          'matched_material': pdata['created_material'].toString(),
          'match_status': 'matched',
        });
        continue;
      }
      final created = await createMaterial(
        grade: (pdata['grade'] ?? 'Unknown').toString(),
        form: (pdata['form'] ?? 'other').toString(),
        sizeLabel: (pdata['size_label'] ?? 'unknown').toString(),
        unit: (pdata['unit'] ?? 'ea').toString(),
        notes: pdata['notes']?.toString(),
      );
      await updateMaterialProposal(line.materialProposalId!, {
        'status': 'approved',
        'created_material': created.id,
      });
      await updatePurchaseDraftLine(line.id, {
        'matched_material': created.id,
        'match_status': 'matched',
      });
    }

    // Reload lines after material resolution
    final freshLineRecs = await getPurchaseDraftLines(draftId);
    final freshLines = freshLineRecs.map(PurchaseDraftLine.fromRecord).toList();

    final supplierId = await _resolveDraftSupplierId(draft, draftRec);

    // Invoice # from draft, or recover from attachment filenames (e.g. 3525554_in_….pdf)
    var invoiceNo = (draft.invoice ?? '').trim();
    if (invoiceNo.isEmpty) {
      invoiceNo = _invoiceFromAttachmentNames(draft.attachmentNames) ?? '';
    }

    final purchase = await createPurchase(
      purchaseDate: draft.purchaseDate ?? DateTime.now(),
      supplierId: supplierId,
      orderReference: draft.orderReference,
      invoice: invoiceNo.isEmpty ? null : invoiceNo,
      notes: [
        if (draft.notes != null && draft.notes!.trim().isNotEmpty) draft.notes!.trim(),
        if (draft.tracking != null && draft.tracking!.trim().isNotEmpty)
          'Tracking: ${draft.tracking!.trim()}',
      ].where((s) => s.isNotEmpty).join('\n'),
      total: draft.total,
      currency: draft.currency,
    );

    final purchaseId = purchase.id as String;

    for (var i = 0; i < freshLines.length; i++) {
      final line = freshLines[i];
      final lineRec = freshLineRecs[i];
      List<http.MultipartFile>? millCertFiles;
      if (line.lineType == 'material' && line.millCertNames.isNotEmpty) {
        millCertFiles = await _millCertPartsFromDraftLine(lineRec, line.millCertNames);
      }
      // Normalize GST/HST → GST so the purchase editor checkbox recognizes it.
      var taxDesc = line.description;
      if (line.lineType == 'tax') {
        final d = (taxDesc ?? '').toUpperCase();
        if (d.contains('GST')) taxDesc = 'GST';
        if (d.contains('PST') && !d.contains('GST')) taxDesc = 'PST';
        if ((taxDesc ?? '').trim().isEmpty) taxDesc = 'Tax';
      }
      // Shipping: keep "Next Day Air" etc.; never force the word "Shipping".
      String? shipDesc;
      if (line.lineType == 'shipping') {
        final raw = (line.description ?? '').trim();
        if (raw.isNotEmpty && raw.toLowerCase() != 'shipping') {
          shipDesc = raw;
        } else if (line.unitCost != null &&
            (line.unitCost! - 34.95).abs() < 0.01) {
          shipDesc = 'Next Day Air';
        } else {
          shipDesc = null; // empty description on shipping line
        }
      }
      final toolId = line.lineType == 'item'
          ? _relationId(line.matchedToolId)
          : null;
      await createPurchaseItem(
        purchaseId: purchaseId,
        toolId: toolId,
        materialId: line.lineType == 'material' ? line.matchedMaterialId : null,
        quantity: (line.lineType == 'shipping' || line.lineType == 'tax')
            ? 1
            : line.quantity,
        unitCost: line.unitCost,
        lineType: line.lineType,
        description: line.lineType == 'shipping'
            ? shipDesc
            : line.lineType == 'tax'
                ? taxDesc
                : (line.description ?? line.partNumber),
        heatLot: line.heatLot,
        millCertFiles: millCertFiles,
      );
    }

    // Prefer invoice PDF(s); drop order-ack when an invoice file is present
    await _copyDraftAttachmentsToPurchase(draftRec, purchaseId);

    await updatePurchaseDraft(draftId, {
      'status': 'approved',
      'approved_purchase': purchase.id,
    });

    return purchaseId;
  }

  /// Supplier from draft, linked ingest vendor, or company_name match.
  Future<String?> _resolveDraftSupplierId(
    PurchaseDraft draft,
    dynamic draftRec,
  ) async {
    final existing = draft.supplierId?.trim();
    if (existing != null && existing.isNotEmpty) return existing;

    try {
      final expand = draftRec.expand;
      if (expand != null) {
        final vendor = expand['email_ingest_vendor'];
        final raw = (vendor is List && vendor.isNotEmpty) ? vendor[0] : vendor;
        if (raw != null) {
          final data = raw.data as Map<String, dynamic>? ?? {};
          final linked = data['supplier']?.toString();
          if (linked != null && linked.isNotEmpty) return linked;
          // Expanded supplier on the vendor row
          try {
            final vExpand = raw.expand;
            final sup = vExpand?['supplier'];
            final sRaw = (sup is List && sup.isNotEmpty) ? sup[0] : sup;
            final sid = sRaw?.id?.toString();
            if (sid != null && sid.isNotEmpty) return sid;
          } catch (_) {}
        }
      }
    } catch (_) {}

    final needles = <String>[];
    final vendorName = draft.vendorName?.trim();
    final vendorKey = draft.vendorKey?.trim().toLowerCase();
    if (vendorName != null && vendorName.isNotEmpty) needles.add(vendorName);
    if (vendorKey == 'mcmaster') {
      needles.addAll(['McMaster-Carr', 'McMaster', 'McMaster Carr']);
    } else if (vendorKey == 'dgi_supply') {
      needles.addAll(['DGI Supply', 'DGI Supply Canada', 'DGI']);
    } else if (vendorKey != null && vendorKey.isNotEmpty) {
      needles.add(vendorKey);
    }

    if (needles.isEmpty) return null;
    try {
      final suppliers = await getSuppliers();
      for (final needle in needles) {
        final n = needle.toLowerCase();
        for (final s in suppliers) {
          final name = (s.data['company_name'] ?? '').toString().toLowerCase();
          if (name.isEmpty) continue;
          if (name == n || name.contains(n) || n.contains(name)) {
            return s.id as String;
          }
        }
      }
    } catch (e) {
      print('Error resolving draft supplier by name: $e');
    }
    return null;
  }

  Future<List<http.MultipartFile>> _millCertPartsFromDraftLine(
    dynamic lineRec,
    List<String> filenames,
  ) async {
    final out = <http.MultipartFile>[];
    for (final name in filenames) {
      if (name.trim().isEmpty) continue;
      try {
        final bytes = await downloadRecordFile(lineRec, name);
        if (bytes.isEmpty) continue;
        out.add(
          http.MultipartFile.fromBytes(
            'mill_certs+',
            bytes,
            filename: name,
          ),
        );
      } catch (e) {
        print('Could not copy mill cert $name from draft line: $e');
      }
    }
    return out;
  }

  Future<void> _copyDraftAttachmentsToPurchase(
    dynamic draftRec,
    String purchaseId,
  ) async {
    final data = draftRec.data as Map<String, dynamic>? ?? {};
    final names = <String>[];
    final raw = data['attachments'];
    if (raw is List) {
      names.addAll(raw.map((e) => e.toString()).where((s) => s.isNotEmpty));
    } else if (raw != null && raw.toString().isNotEmpty) {
      names.add(raw.toString());
    }
    if (names.isEmpty) return;

    // Prefer invoice PDFs; if any look like invoices, skip order-ack / confirmation.
    final toCopy = _preferInvoiceAttachmentNames(names);

    final uploads = <http.MultipartFile>[];
    for (final name in toCopy) {
      try {
        final bytes = await downloadRecordFile(draftRec, name);
        if (bytes.isEmpty) continue;
        uploads.add(
          http.MultipartFile.fromBytes(
            'attachments+',
            bytes,
            filename: name,
          ),
        );
      } catch (e) {
        print('Could not copy draft attachment $name: $e');
      }
    }
    if (uploads.isEmpty) return;
    try {
      await uploadPurchaseAttachments(purchaseId, uploads);
    } catch (e) {
      print('Error uploading draft attachments to purchase: $e');
    }
  }

  /// Relation field → id string (handles raw id, expand map, or toString noise).
  static String? _relationId(dynamic value) {
    if (value == null) return null;
    if (value is String) {
      final s = value.trim();
      if (s.isEmpty || s == 'null') return null;
      return s;
    }
    if (value is Map) {
      final id = value['id']?.toString().trim();
      if (id != null && id.isNotEmpty && id != 'null') return id;
    }
    try {
      final id = (value as dynamic).id?.toString().trim();
      if (id != null && id.isNotEmpty && id != 'null') return id;
    } catch (_) {}
    final s = value.toString().trim();
    if (s.isEmpty || s == 'null' || s.startsWith('Instance of')) return null;
    return s;
  }

  static bool _isOrderAckFilename(String name) {
    final n = name.toLowerCase();
    return n.contains('ord_ack') ||
        n.contains('order_ack') ||
        n.contains('acknowledg') ||
        n.contains('confirmation') ||
        n.contains('confirm');
  }

  static bool _isImageOrLogoFilename(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.jpg') ||
        n.endsWith('.jpeg') ||
        n.endsWith('.png') ||
        n.endsWith('.gif') ||
        n.endsWith('.webp') ||
        n.endsWith('.bmp') ||
        n.endsWith('.svg') ||
        n.endsWith('.ico')) {
      return true;
    }
    return n.contains('logo') ||
        n.contains('dgilog') ||
        n.contains('signature') ||
        n.contains('spacer') ||
        n.contains('pixel');
  }

  static bool _isInvoiceFilename(String name) {
    final n = name.toLowerCase();
    if (_isOrderAckFilename(n) || _isImageOrLogoFilename(n)) return false;
    if (n.contains('invoice') ||
        n.contains('inv_') ||
        n.startsWith('inv-') ||
        n.startsWith('inv.')) {
      return true;
    }
    // Live DGI: 3525554_in_….pdf
    return RegExp(r'\d{5,12}_in[_\-.]').hasMatch(n);
  }

  /// When invoice PDFs exist, copy only those. Else non-ack PDFs. Else all.
  static List<String> _preferInvoiceAttachmentNames(List<String> names) {
    final docs = names.where((n) => !_isImageOrLogoFilename(n)).toList();
    final invoices = docs.where(_isInvoiceFilename).toList();
    if (invoices.isNotEmpty) return invoices;
    final nonAck = docs.where((n) => !_isOrderAckFilename(n)).toList();
    if (nonAck.isNotEmpty) return nonAck;
    return docs.isNotEmpty ? docs : names;
  }

  static String? _invoiceFromAttachmentNames(List<String> names) {
    for (final name in names) {
      final m = RegExp(
        r'(?:invoice|inv)[_\s.\-]*#?\s*(\d{5,12})',
        caseSensitive: false,
      ).firstMatch(name);
      if (m != null) return m.group(1);
      final m2 = RegExp(r'(\d{5,12})_in[_\-.]', caseSensitive: false)
          .firstMatch(name);
      if (m2 != null) return m2.group(1);
    }
    return null;
  }

  Future<void> rejectPurchaseDraft(String draftId) async {
    await updatePurchaseDraft(draftId, {'status': 'rejected'});
  }

  // ============================================================================
  // INVENTORY HISTORY LOGGING
  // ============================================================================

  /// Log an inventory history entry
  /// 
  /// [toolId] - ID of the tool
  /// [locationId] - Primary location ID for this action
  /// [action] - Type of action: 'add', 'remove', 'transfer_in', 'transfer_out', 'edit'
  /// [quantity] - Quantity involved in the action
  /// [quantityBefore] - Quantity at location before the action
  /// [quantityAfter] - Quantity at location after the action
  /// [relatedLocationId] - For transfers: the other location involved
  /// [notes] - Optional notes about the action
  /// [toolLife] - Optional tool life in hours
  Future<void> logInventoryHistory({
    required String toolId,
    required String locationId,
    required String action,
    required int quantity,
    required int quantityBefore,
    required int quantityAfter,
    String? relatedLocationId,
    String? notes,
    double? toolLife,
  }) async {
    try {
      final body = {
        'tool': toolId,
        'location': locationId,
        'action': action,
        'quantity': quantity,
        'quantity_before': quantityBefore,
        'quantity_after': quantityAfter,
      };
      
      // Add optional fields only if provided
      if (relatedLocationId != null && relatedLocationId.isNotEmpty) {
        body['related_location'] = relatedLocationId;
      }
      if (notes != null && notes.isNotEmpty) {
        body['notes'] = notes;
      }
      if (toolLife != null) {
        body['tool_life'] = toolLife;
      }
      
      print('📝 Attempting to log history:');
      print('   Action: $action');
      print('   Tool: $toolId');
      print('   Location: $locationId');
      print('   Related Location: $relatedLocationId');
      print('   Quantity: $quantity (type: ${quantity.runtimeType})');
      print('   Quantity Before: $quantityBefore (type: ${quantityBefore.runtimeType})');
      print('   Quantity After: $quantityAfter (type: ${quantityAfter.runtimeType})');
      print('   Body being sent: $body');
      
      await pb.collection('inventory_history').create(body: body);
      print('✅ History logged successfully: $action');
    } catch (e) {
      print('❌ ERROR logging inventory history:');
      print('   Action: $action');
      print('   Tool: $toolId');
      print('   Location: $locationId');
      print('   Related Location: $relatedLocationId');
      print('   Quantities: $quantityBefore → $quantityAfter');
      print('   Full error: $e');
      // Don't rethrow - we don't want history logging to break the main operation
      // But we do want to see the error clearly in console
    }
  }

  /// Get inventory history for a specific tool
  /// [limit] - Maximum number of records to return (default: 5)
  /// [sort] - Sort order (default: '-created' for newest first)
  Future<List<dynamic>> getInventoryHistory({
    required String toolId,
    int limit = 5,
    String sort = '-created',
  }) async {
    try {
      final records = await pb.collection('inventory_history').getList(
        page: 1,
        perPage: limit,
        filter: 'tool = "$toolId"',
        sort: sort,
        expand: 'location,related_location',
      );
      return records.items;
    } catch (e) {
      print('Error getting inventory history: $e');
      return [];
    }
  }

  // ============================================================================
  // TOOL USAGE (performance stats)
  // ============================================================================

  /// Get all tool_usage records for a tool (newest first).
  Future<List<dynamic>> getToolUsage({
    required String toolId,
    String sort = '-used_at',
  }) async {
    try {
      final records = await pb.collection('tool_usage').getFullList(
        filter: 'tool = "$toolId"',
        sort: sort,
        expand: 'machine',
      );
      return records;
    } catch (e) {
      print('Error getting tool usage: $e');
      return [];
    }
  }

  Future<void> createToolUsage({
    required String toolId,
    required int minutesUsed,
    required String outcome, // worn | broken
    required String material,
    DateTime? usedAt,
    String? notes,
    String? machineLocationId,
  }) async {
    try {
      await pb.collection('tool_usage').create(
        body: {
          'tool': toolId,
          'minutes_used': minutesUsed,
          'outcome': outcome,
          'material': material,
          if (usedAt != null) 'used_at': usedAt.toIso8601String(),
          if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
          if (machineLocationId != null && machineLocationId.trim().isNotEmpty)
            'machine': machineLocationId.trim(),
        },
      );
    } catch (e) {
      print('Error creating tool usage: $e');
      rethrow;
    }
  }

  /// Get all inventory history for a tool (for "View All" functionality)
  Future<List<dynamic>> getAllInventoryHistory({
    required String toolId,
    String sort = '-created',
  }) async {
    try {
      final records = await pb.collection('inventory_history').getFullList(
        filter: 'tool = "$toolId"',
        sort: sort,
        expand: 'location,related_location',
      );
      return records;
    } catch (e) {
      print('Error getting all inventory history: $e');
      return [];
    }
  }

  /// Helper method to get current quantity at a location before making changes
  Future<int> getCurrentQuantityAtLocation({
    required String toolId,
    required String locationId,
  }) async {
    try {
      final records = await pb.collection('tool_locations').getFullList(
        filter: 'tool = "$toolId" && location = "$locationId"',
      );
      
      if (records.isEmpty) {
        return 0;
      }
      
      return (records.first.data['quantity'] ?? 0) as int;
    } catch (e) {
      print('Error getting current quantity: $e');
      return 0;
    }
  }

  /// Get historical locations where this tool was added (for quick-add suggestions)
  /// Returns last 3 unique locations where action = 'add' from bins/shelves/toolboxes only
  Future<List<String>> getHistoricalAddLocations({
    required String toolId,
    int limit = 3,
  }) async {
    try {
      // Get history records where tool was added
      final records = await pb.collection('inventory_history').getFullList(
        filter: 'tool = "$toolId" && action = "add"',
        sort: '-created',
        expand: 'location',
      );

      final historicalLocationIds = <String>{};

      for (final record in records) {
        if (historicalLocationIds.length >= limit) break;

        final locationId = record.data['location'];
        if (locationId == null) continue;

        // Check if location is expanded
        final expandedData = record.expand?['location'];
        if (expandedData == null) continue;

        // Handle if expandedData is a List or single object
        dynamic locationRecord;
        if (expandedData is List && expandedData.isNotEmpty) {
          locationRecord = expandedData[0];
        } else {
          locationRecord = expandedData;
        }

        // Get location type
        final locationType = locationRecord.data['type']?.toString().toLowerCase() ?? '';

        // Only include bins, shelves, toolboxes
        if (locationType == 'toolbox' ||
            locationType == 'shelf' ||
            locationType == 'bin') {
          historicalLocationIds.add(locationId);
        }
      }

      return historicalLocationIds.toList();
    } catch (e) {
      print('Error getting historical add locations: $e');
      return [];
    }
  }

  // ============================================================================
  // SUBCATEGORY MANAGEMENT
  // ============================================================================

  // Get all subcategories (sorted by sort_order)
  Future<List<dynamic>> getSubcategories() async {
    try {
      final records = await pb.collection('subcategories').getFullList(
        sort: 'sort_order,name',
      );
      return records;
    } catch (e) {
      print('Error getting subcategories: $e');
      rethrow;
    }
  }

  // Get top-level subcategories for a category
  Future<List<dynamic>> getTopLevelSubcategories(String categoryId) async {
    try {
      final records = await pb.collection('subcategories').getFullList(
        filter: 'category = "$categoryId"',
        sort: 'sort_order,name',
      );
      return records;
    } catch (e) {
      print('Error getting top-level subcategories: $e');
      rethrow;
    }
  }

  // Get child subcategories of a parent
  Future<List<dynamic>> getChildSubcategories(String parentId) async {
    try {
      final records = await pb.collection('subcategories').getFullList(
        filter: 'parent_subcategory = "$parentId"',
        sort: 'sort_order,name',
      );
      return records;
    } catch (e) {
      print('Error getting child subcategories: $e');
      rethrow;
    }
  }

  // Create subcategory
  Future<void> createSubcategory({
    required String name,
    String? categoryId,
    String? parentSubcategoryId,
    required int sortOrder,
    String? label, // NEW: Label for this subcategory itself
    String? customLabel,
    String? attributeListId,
    String? displayMode, // dropdown or buttons
    String? fieldType, // NEW: selection, text, number
  }) async {
    try {
      final body = <String, dynamic>{
        'name': name,
        'sort_order': sortOrder,
      };
      
      // For child subcategories, only set parent_subcategory
      // For top-level subcategories, only set category
      if (parentSubcategoryId != null) {
        body['parent_subcategory'] = parentSubcategoryId;
        print('DEBUG createSubcategory: Setting parent_subcategory=$parentSubcategoryId for "$name"');
        // Don't set category for child subcategories
      } else if (categoryId != null) {
        body['category'] = categoryId;
        print('DEBUG createSubcategory: Setting category=$categoryId for "$name"');
      }
      
      if (label != null && label.isNotEmpty) {
        body['label'] = label;
      }
      
      if (customLabel != null && customLabel.isNotEmpty) {
        body['custom_label'] = customLabel;
      }
      
      if (attributeListId != null) {
        body['attribute_list'] = attributeListId;
      }
      
      if (displayMode != null) {
        body['display_mode'] = displayMode;
      }
      
      if (fieldType != null) {
        body['field_type'] = fieldType;
      }
      
      print('DEBUG createSubcategory: Creating "$name" with body: $body');
      await pb.collection('subcategories').create(body: body);
      print('Subcategory created: $name');
    } catch (e) {
      print('Error creating subcategory: $e');
      rethrow;
    }
  }

  // Update subcategory
  Future<void> updateSubcategory({
    required String subcategoryId,
    required String name,
    required int sortOrder,
    String? label, // NEW: Label for this subcategory itself
    String? customLabel,
    String? attributeListId,
    String? parentSubcategoryId,
    String? displayMode, // dropdown or buttons
    String? fieldType, // NEW: selection, text, number
  }) async {
    try {
      final body = <String, dynamic>{
        'name': name,
        'sort_order': sortOrder,
      };
      
      // Always set label and custom_label (can be null to clear)
      body['label'] = label;
      body['custom_label'] = customLabel;
      
      // Always set attribute_list (can be null to clear)
      body['attribute_list'] = attributeListId;
      
      // If setting parent_subcategory, clear category
      if (parentSubcategoryId != null) {
        body['parent_subcategory'] = parentSubcategoryId;
        body['category'] = null; // Explicitly clear category for child subcategories
      }
      
      if (displayMode != null) {
        body['display_mode'] = displayMode;
      }
      
      if (fieldType != null) {
        body['field_type'] = fieldType;
      }
      
      await pb.collection('subcategories').update(subcategoryId, body: body);
      print('Subcategory updated: $subcategoryId');
    } catch (e) {
      print('Error updating subcategory: $e');
      rethrow;
    }
  }

  // Delete subcategory
  Future<void> deleteSubcategory(String subcategoryId) async {
    try {
      await pb.collection('subcategories').delete(subcategoryId);
      print('Subcategory deleted: $subcategoryId');
    } catch (e) {
      print('Error deleting subcategory: $e');
      rethrow;
    }
  }

  // Check if subcategory has children
  Future<bool> subcategoryHasChildren(String subcategoryId) async {
    try {
      final records = await pb.collection('subcategories').getFullList(
        filter: 'parent_subcategory = "$subcategoryId"',
      );
      return records.isNotEmpty;
    } catch (e) {
      print('Error checking subcategory children: $e');
      return false;
    }
  }

  // Check if subcategory is used in inventory
  Future<int> getSubcategoryInventoryCount(String subcategoryName) async {
    try {
      final records = await pb.collection('inventory').getFullList(
        filter: 'subcategory = "$subcategoryName"',
      );
      return records.length;
    } catch (e) {
      print('Error checking subcategory inventory: $e');
      return 0;
    }
  }

  // ============================================================================
  // ATTRIBUTE LISTS MANAGEMENT
  // ============================================================================

  // Get all attribute lists
  Future<List<dynamic>> getAttributeLists() async {
    try {
      final records = await pb.collection('attribute_lists').getFullList(
        sort: 'name',
      );
      return records;
    } catch (e) {
      print('Error getting attribute lists: $e');
      rethrow;
    }
  }

  // Create attribute list
  Future<void> createAttributeList({
    required String name,
    String? displayMode, // NEW: dropdown or buttons
  }) async {
    try {
      final body = <String, dynamic>{'name': name};
      if (displayMode != null) {
        body['display_mode'] = displayMode;
      }
      await pb.collection('attribute_lists').create(body: body);
      print('Attribute list created: $name');
    } catch (e) {
      print('Error creating attribute list: $e');
      rethrow;
    }
  }

  // Update attribute list
  Future<void> updateAttributeList({
    required String listId,
    required String name,
    String? displayMode, // NEW: dropdown or buttons
  }) async {
    try {
      final body = <String, dynamic>{'name': name};
      if (displayMode != null) {
        body['display_mode'] = displayMode;
      }
      await pb.collection('attribute_lists').update(listId, body: body);
      print('Attribute list updated: $listId');
    } catch (e) {
      print('Error updating attribute list: $e');
      rethrow;
    }
  }

  // Delete attribute list
  Future<void> deleteAttributeList(String listId) async {
    try {
      await pb.collection('attribute_lists').delete(listId);
      print('Attribute list deleted: $listId');
    } catch (e) {
      print('Error deleting attribute list: $e');
      rethrow;
    }
  }

  // Get attribute values for a list
  Future<List<dynamic>> getAttributeValues(String listId) async {
    try {
      final records = await pb.collection('attribute_values').getFullList(
        filter: 'attribute_list = "$listId"',
        sort: 'sort_order,value',
      );
      return records;
    } catch (e) {
      print('Error getting attribute values: $e');
      rethrow;
    }
  }

  // Create attribute value
  Future<void> createAttributeValue({
    required String listId,
    required String value,
    required int sortOrder,
  }) async {
    try {
      await pb.collection('attribute_values').create(body: {
        'attribute_list': listId,
        'value': value,
        'sort_order': sortOrder,
      });
      print('Attribute value created: $value');
    } catch (e) {
      print('Error creating attribute value: $e');
      rethrow;
    }
  }

  // Update attribute value
  Future<void> updateAttributeValue({
    required String valueId,
    required String value,
    required int sortOrder,
  }) async {
    try {
      await pb.collection('attribute_values').update(valueId, body: {
        'value': value,
        'sort_order': sortOrder,
      });
      print('Attribute value updated: $valueId');
    } catch (e) {
      print('Error updating attribute value: $e');
      rethrow;
    }
  }

  // Delete attribute value
  Future<void> deleteAttributeValue(String valueId) async {
    try {
      await pb.collection('attribute_values').delete(valueId);
      print('Attribute value deleted: $valueId');
    } catch (e) {
      print('Error deleting attribute value: $e');
      rethrow;
    }
  }

  // ============================================================================
  // TOOL IMPORT FROM WEB (MCP Server Integration)
  // ============================================================================

  /// Import tool specifications from vendor website using MCP server
  /// 
  /// This calls the MCP server which uses Ollama/Qwen2.5 to extract tool specs
  /// from vendor websites intelligently.
  /// 
  /// Parameters:
  /// - [brand]: Brand name (for logging/display)
  /// - [urlPattern]: URL pattern with {model} placeholder (e.g., "https://example.com/{model}")
  /// - [modelNumber]: Tool model number (required if urlPattern is provided)
  /// - [url]: Direct URL to tool page (optional, overrides urlPattern)
  /// 
  /// Returns a Map with:
  /// - 'success': bool - whether the import succeeded
  /// - 'data': Map - extracted tool specs if successful
  /// - 'source_url': String - the URL that was scraped
  /// - 'error': String - error message if failed
  Future<Map<String, dynamic>?> importToolSpecs({
    required String brand,
    String? urlPattern,
    String? modelNumber,
    String? url,
  }) async {
    try {
      // MCP Server URL - change this to match your setup
      // For production, this could be loaded from app_settings
      const mcpServerUrl = AppConfig.mcpUrl;
      
      // Build URL from pattern if provided
      String? finalUrl = url;
      if (finalUrl == null && urlPattern != null && modelNumber != null) {
        finalUrl = urlPattern.replaceAll('{model}', modelNumber);
      }
      
      if (finalUrl == null) {
        return {
          'success': false,
          'error': 'No URL or URL pattern provided for import',
        };
      }
      
      final requestBody = {
        'brand': brand,
        'url': finalUrl,
      };
      
      print('🔍 Importing tool specs from MCP server...');
      print('   Brand: $brand');
      print('   URL: $finalUrl');
      
      final response = await http.post(
        Uri.parse('$mcpServerUrl/api/extract-tool-specs'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode(requestBody),
      ).timeout(const Duration(seconds: 180)); // LLM extraction can take time
      
      if (response.statusCode == 200) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        
        if (data['success'] == true) {
          print('✅ Tool specs imported successfully');
          print('   Source: ${data['source_url']}');
          return {
            'success': true,
            'data': data['data'],
            'source_url': data['source_url'],
          };
        } else {
          print('❌ Import failed: ${data['error']}');
          return {
            'success': false,
            'error': data['error'] ?? 'Unknown error',
          };
        }
      } else {
        print('❌ MCP Server returned status ${response.statusCode}');
        return {
          'success': false,
          'error': 'Server returned status ${response.statusCode}',
        };
      }
    } on http.ClientException catch (e) {
      print('❌ Network error connecting to MCP server: $e');
      return {
        'success': false,
        'error': 'Cannot connect to import server. Make sure it is running.',
      };
    } on TimeoutException catch (e) {
      print('❌ Import timed out: $e');
      return {
        'success': false,
        'error': 'Import timed out. This can happen on first run while the model loads. Try again.',
      };
    } catch (e) {
      print('❌ Unexpected error during import: $e');
      return {
        'success': false,
        'error': 'Unexpected error: $e',
      };
    }
  }

  /// Lists image URLs found on a product page (via MCP server HTML parse).
  Future<Map<String, dynamic>> extractPageImages(String pageUrl) async {
    const mcpServerUrl = AppConfig.mcpUrl;
    try {
      final response = await http
          .post(
            Uri.parse('$mcpServerUrl/api/extract-page-images'),
            headers: {'Content-Type': 'application/json'},
            body: json.encode({'url': pageUrl}),
          )
          .timeout(const Duration(seconds: 45));

      final data = json.decode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        return {
          'success': false,
          'error': data['error']?.toString() ??
              'Server returned status ${response.statusCode}',
        };
      }
      if (data['success'] == true) {
        return {
          'success': true,
          'images': data['images'],
          'source_url': data['source_url'],
        };
      }
      return {
        'success': false,
        'error': data['error']?.toString() ?? 'Unknown error',
        'source_url': data['source_url'],
      };
    } on TimeoutException {
      return {'success': false, 'error': 'Timed out while loading page images.'};
    } on http.ClientException catch (e) {
      return {
        'success': false,
        'error': 'Cannot connect to import server. Make sure it is running. ($e)',
      };
    } catch (e) {
      return {'success': false, 'error': 'Unexpected error: $e'};
    }
  }

  /// Downloads image bytes via MCP (avoids CORS when running on web).
  Future<Uint8List?> fetchImageBytesViaMcp(String imageUrl) async {
    const mcpServerUrl = AppConfig.mcpUrl;
    try {
      final response = await http
          .post(
            Uri.parse('$mcpServerUrl/api/fetch-image'),
            headers: {'Content-Type': 'application/json'},
            body: json.encode({'url': imageUrl}),
          )
          .timeout(const Duration(seconds: 60));

      final data = json.decode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200 || data['success'] != true) {
        print(
          '❌ fetch-image failed: ${data['error'] ?? response.statusCode}',
        );
        return null;
      }
      final b64 = data['content_base64'] as String?;
      if (b64 == null || b64.isEmpty) return null;
      return base64Decode(b64);
    } catch (e) {
      print('❌ fetchImageBytesViaMcp: $e');
      return null;
    }
  }

  /// Toolpath DFM analysis via MCP (server holds TOOLPATH_API_KEY).
  ///
  /// Returns `{success, data?, error?}` where `data` is the analysis summary
  /// (bbox inches, feature counts, stock_suggest_in, toolpath_part_id, …).
  Future<Map<String, dynamic>> analyzeCadViaToolpath({
    required String filename,
    required List<int> bytes,
  }) async {
    const mcpServerUrl = AppConfig.mcpUrl;
    try {
      final response = await http
          .post(
            Uri.parse('$mcpServerUrl/api/toolpath/analyze'),
            headers: {'Content-Type': 'application/json'},
            body: json.encode({
              'filename': filename,
              'content_base64': base64Encode(bytes),
            }),
          )
          .timeout(const Duration(seconds: 360));

      final data = json.decode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200) {
        return {
          'success': false,
          'error': data['error']?.toString() ??
              'Server returned status ${response.statusCode}',
        };
      }
      if (data['success'] == true) {
        return {
          'success': true,
          'data': data['data'],
        };
      }
      return {
        'success': false,
        'error': data['error']?.toString() ?? 'Toolpath analysis failed',
      };
    } on TimeoutException {
      return {
        'success': false,
        'error': 'Toolpath analysis timed out. Try again.',
      };
    } on http.ClientException catch (e) {
      return {
        'success': false,
        'error':
            'Cannot reach analysis server (MCP). Is dharmacore-mcp running? ($e)',
      };
    } catch (e) {
      return {'success': false, 'error': 'Unexpected error: $e'};
    }
  }

  // ============================================================================
  // PURCHASE TRACKING
  // ============================================================================

  Future<List<dynamic>> getPurchases({String? supplierId}) async {
    try {
      if (supplierId != null && supplierId.isNotEmpty) {
        return await pb.collection('purchases').getFullList(
          filter: 'supplier = "$supplierId"',
          sort: '-purchase_date',
          expand: 'supplier',
        );
      }
      return await pb.collection('purchases').getFullList(
        sort: '-purchase_date',
        expand: 'supplier',
      );
    } catch (e) {
      print('Error getting purchases: $e');
      rethrow;
    }
  }

  Future<dynamic> createPurchase({
    required DateTime purchaseDate,
    String? supplierId,
    String? orderReference,
    String? invoice,
    String? notes,
    double? total,
    String currency = 'CAD',
  }) async {
    try {
      final body = <String, dynamic>{
        'purchase_date': purchaseDate.toIso8601String().split('T').first,
        'currency': currency == 'USD' ? 'USD' : 'CAD',
      };
      if (supplierId != null && supplierId.isNotEmpty) body['supplier'] = supplierId;
      if (orderReference != null && orderReference.isNotEmpty) {
        body['order_reference'] = orderReference;
      }
      if (invoice != null && invoice.isNotEmpty) body['invoice'] = invoice;
      if (notes != null && notes.isNotEmpty) body['notes'] = notes;
      if (total != null) body['total'] = total;
      final record = await pb.collection('purchases').create(body: body);
      return record;
    } catch (e) {
      print('Error creating purchase: $e');
      rethrow;
    }
  }

  Future<void> updatePurchase(String id, {
    DateTime? purchaseDate,
    String? supplierId,
    String? orderReference,
    String? invoice,
    String? notes,
    double? total,
    String? currency,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (purchaseDate != null) body['purchase_date'] = purchaseDate.toIso8601String().split('T').first;
      if (supplierId != null) body['supplier'] = supplierId.isEmpty ? null : supplierId;
      if (orderReference != null) body['order_reference'] = orderReference;
      if (invoice != null) body['invoice'] = invoice;
      if (notes != null) body['notes'] = notes;
      if (total != null) body['total'] = total;
      if (currency != null) {
        body['currency'] = currency == 'USD' ? 'USD' : 'CAD';
      }
      if (body.isEmpty) return;
      await pb.collection('purchases').update(id, body: body);
    } catch (e) {
      print('Error updating purchase: $e');
      rethrow;
    }
  }

  Future<void> deletePurchase(String id) async {
    try {
      final items = await pb.collection('purchase_items').getFullList(filter: 'purchase = "$id"');
      for (final item in items) {
        await pb.collection('purchase_items').delete(item.id);
      }
      await pb.collection('purchases').delete(id);
    } catch (e) {
      print('Error deleting purchase: $e');
      rethrow;
    }
  }

  // ============================================================================
  // OUTBOUND PURCHASE ORDERS (vendor PDFs)
  // ============================================================================

  Future<String> allocatePurchaseOrderNumber() async {
    final settings = await getAppSettings();
    final settingsId = settings.id as String;
    var next =
        (settings.data['next_purchase_order_number'] as num?)?.toInt() ?? 1001;
    if (next < 1001) next = 1001;

    // Prefer the next number after the highest existing PO (e.g. 3050 → 3051)
    // so the counter cannot drift behind the shop's 3000-series numbers.
    try {
      final existing = await pb.collection('purchase_orders').getFullList(
        fields: 'id,po_number',
      );
      var maxExisting = 0;
      for (final r in existing) {
        final raw = '${r.data['po_number'] ?? ''}'.trim();
        final digits = raw.replaceAll(RegExp(r'\D'), '');
        final n = int.tryParse(digits) ?? 0;
        if (n > maxExisting) maxExisting = n;
      }
      if (maxExisting + 1 > next) next = maxExisting + 1;
    } catch (e) {
      print('Error scanning purchase order numbers: $e');
    }

    // Shop POs use bare numbers (3050, 3051) — no "PO" prefix in the field.
    final assigned = '$next';
    await pb.collection('app_settings').update(settingsId, body: {
      'next_purchase_order_number': next + 1,
    });
    return assigned;
  }

  Future<List<dynamic>> getPurchaseOrders() async {
    try {
      // Live shop PB 400s on multi-field sorts that include `created`.
      return await pb.collection('purchase_orders').getFullList(
        sort: '-po_date',
        expand: 'supplier,job',
      );
    } catch (e) {
      print('Error getting purchase orders (with expand): $e');
      try {
        return await pb.collection('purchase_orders').getFullList(
          sort: '-po_date',
        );
      } catch (e2) {
        print('Error getting purchase orders: $e2');
        rethrow;
      }
    }
  }

  Future<dynamic> getPurchaseOrder(String id) async {
    try {
      return await pb.collection('purchase_orders').getOne(
        id,
        expand: 'supplier,job',
      );
    } catch (e) {
      print('Error getting purchase order: $e');
      rethrow;
    }
  }

  Future<dynamic> createPurchaseOrder({
    required String poNumber,
    required DateTime poDate,
    required String status,
    String? supplierId,
    String? jobId,
    String? notes,
    String? shipTo,
    String? orderReference,
    bool includeGst = false,
    bool includePst = false,
    double? deposit,
    String currency = 'CAD',
    double? total,
  }) async {
    try {
      final body = <String, dynamic>{
        'po_number': poNumber,
        'po_date': poDate.toIso8601String().split('T').first,
        'status': status,
        'currency': currency == 'USD' ? 'USD' : 'CAD',
        'include_gst': includeGst,
        'include_pst': includePst,
      };
      if (supplierId != null && supplierId.isNotEmpty) {
        body['supplier'] = supplierId;
      }
      if (jobId != null && jobId.isNotEmpty) body['job'] = jobId;
      if (notes != null) body['notes'] = notes;
      if (shipTo != null) body['ship_to'] = shipTo;
      if (orderReference != null) body['order_reference'] = orderReference;
      if (deposit != null) body['deposit'] = deposit;
      if (total != null) body['total'] = total;
      return await pb.collection('purchase_orders').create(body: body);
    } catch (e) {
      print('Error creating purchase order: $e');
      rethrow;
    }
  }

  Future<void> updatePurchaseOrder(
    String id, {
    String? poNumber,
    DateTime? poDate,
    String? status,
    String? supplierId,
    String? jobId,
    String? notes,
    String? shipTo,
    String? orderReference,
    bool? includeGst,
    bool? includePst,
    double? deposit,
    bool clearDeposit = false,
    String? currency,
    double? total,
    bool clearTotal = false,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (poNumber != null) body['po_number'] = poNumber;
      if (poDate != null) {
        body['po_date'] = poDate.toIso8601String().split('T').first;
      }
      if (status != null) body['status'] = status;
      if (supplierId != null) {
        body['supplier'] = supplierId.isEmpty ? null : supplierId;
      }
      if (jobId != null) body['job'] = jobId.isEmpty ? null : jobId;
      if (notes != null) body['notes'] = notes;
      if (shipTo != null) body['ship_to'] = shipTo;
      if (orderReference != null) body['order_reference'] = orderReference;
      if (includeGst != null) body['include_gst'] = includeGst;
      if (includePst != null) body['include_pst'] = includePst;
      if (clearDeposit) {
        body['deposit'] = null;
      } else if (deposit != null) {
        body['deposit'] = deposit;
      }
      if (currency != null) {
        body['currency'] = currency == 'USD' ? 'USD' : 'CAD';
      }
      if (clearTotal) {
        body['total'] = null;
      } else if (total != null) {
        body['total'] = total;
      }
      if (body.isEmpty) return;
      await pb.collection('purchase_orders').update(id, body: body);
    } catch (e) {
      print('Error updating purchase order: $e');
      rethrow;
    }
  }

  Future<void> deletePurchaseOrder(String id) async {
    try {
      final items = await pb.collection('purchase_order_lines').getFullList(
        filter: 'purchase_order = "$id"',
      );
      for (final item in items) {
        await pb.collection('purchase_order_lines').delete(item.id);
      }
      await pb.collection('purchase_orders').delete(id);
    } catch (e) {
      print('Error deleting purchase order: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getPurchaseOrderLines(String purchaseOrderId) async {
    try {
      // Live shop PB 400s on multi-field sorts that include `created`.
      return await pb.collection('purchase_order_lines').getFullList(
        filter: 'purchase_order = "$purchaseOrderId"',
        sort: 'sort_order',
      );
    } catch (e) {
      print('Error getting purchase order lines: $e');
      rethrow;
    }
  }

  Future<dynamic> createPurchaseOrderLine({
    required String purchaseOrderId,
    required String description,
    required num quantity,
    double? unitPrice,
    int sortOrder = 0,
  }) async {
    try {
      final body = <String, dynamic>{
        'purchase_order': purchaseOrderId,
        'description': description,
        'quantity': quantity,
        'sort_order': sortOrder,
      };
      if (unitPrice != null) body['unit_price'] = unitPrice;
      return await pb.collection('purchase_order_lines').create(body: body);
    } catch (e) {
      print('Error creating purchase order line: $e');
      rethrow;
    }
  }

  Future<void> replacePurchaseOrderLines({
    required String purchaseOrderId,
    required List<Map<String, dynamic>> lines,
  }) async {
    final existing = await getPurchaseOrderLines(purchaseOrderId);
    for (final row in existing) {
      await pb.collection('purchase_order_lines').delete(row.id);
    }
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final desc = '${line['description'] ?? ''}'.trim();
      if (desc.isEmpty) continue;
      final qty = (line['quantity'] as num?) ?? 1;
      final unit = line['unit_price'];
      await createPurchaseOrderLine(
        purchaseOrderId: purchaseOrderId,
        description: desc,
        quantity: qty,
        unitPrice: unit is num ? unit.toDouble() : null,
        sortOrder: i,
      );
    }
  }

  Future<dynamic> getPurchase(String id) async {
    try {
      return await pb.collection('purchases').getOne(id, expand: 'supplier');
    } catch (e) {
      print('Error getting purchase: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getPurchaseItems(String purchaseId) async {
    try {
      return await pb.collection('purchase_items').getFullList(
        filter: 'purchase = "$purchaseId"',
        expand: 'tool,material',
      );
    } catch (e) {
      print('Error getting purchase items: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getPurchaseItemsBySupplier(String supplierId) async {
    try {
      return await pb.collection('purchase_items').getFullList(
        filter: 'purchase.supplier = "$supplierId"',
        expand: 'tool,material',
      );
    } catch (e) {
      print('Error getting purchase items by supplier: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getPurchaseItemsByTool(String toolId) async {
    try {
      return await pb.collection('purchase_items').getFullList(
        filter: 'tool = "$toolId"',
        expand: 'purchase,purchase.supplier,tool',
        sort: '-purchase.purchase_date',
      );
    } catch (e) {
      print('Error getting purchase items by tool: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getPurchaseItemsByMaterial(String materialId) async {
    try {
      return await pb.collection('purchase_items').getFullList(
        filter: 'material = "$materialId" && line_type = "material"',
        expand: 'purchase,purchase.supplier,material',
        sort: '-purchase.purchase_date',
      );
    } catch (e) {
      print('Error getting purchase items by material: $e');
      rethrow;
    }
  }

  /// Distinct heat/lot values from purchase lines for one catalog material.
  Future<List<String>> getHeatLotsForMaterial(String materialId) async {
    if (materialId.trim().isEmpty) return const [];
    try {
      final records = await pb.collection('purchase_items').getFullList(
        filter:
            'material = "$materialId" && line_type = "material" && heat_lot != ""',
        sort: '-purchase.purchase_date',
      );
      final lots = <String>[];
      for (final r in records) {
        final lot = (r.data['heat_lot'] ?? '').toString().trim();
        if (lot.isEmpty) continue;
        final exists = lots.any((x) => x.toLowerCase() == lot.toLowerCase());
        if (!exists) lots.add(lot);
      }
      return lots;
    } catch (e) {
      print('Error getting heat lots for material: $e');
      return const [];
    }
  }

  /// Material catalog ids with purchase lines still waiting to be received
  /// onto the shelf (purchase date on/after [fromDate], remaining qty > 0).
  Future<Set<String>> getMaterialIdsPendingReceiveStock({
    required DateTime fromDate,
  }) async {
    try {
      final items = await pb.collection('purchase_items').getFullList(
        filter: 'line_type = "material" && material != ""',
        expand: 'purchase',
      );
      final cutoff = DateTime(fromDate.year, fromDate.month, fromDate.day);
      final remainingByItem = <String, int>{};
      final materialByItem = <String, String>{};

      for (final r in items) {
        final item = PurchaseItem.fromRecord(r);
        final mid = (item.materialId ?? '').trim();
        if (mid.isEmpty) continue;
        final ordered = item.quantity.round();
        if (ordered <= 0) continue;

        DateTime? purchaseDate;
        try {
          final purchases = r.expand?['purchase'];
          if (purchases == null || purchases.isEmpty) continue;
          final raw = purchases.first.data['purchase_date'];
          if (raw != null) {
            purchaseDate = DateTime.tryParse(raw.toString());
          }
        } catch (_) {}
        if (purchaseDate == null) continue;
        final d = DateTime(
          purchaseDate.year,
          purchaseDate.month,
          purchaseDate.day,
        );
        if (d.isBefore(cutoff)) continue;

        remainingByItem[item.id] = ordered;
        materialByItem[item.id] = mid;
      }
      if (remainingByItem.isEmpty) return {};

      // Subtract pieces already linked to those purchase lines.
      try {
        final pieces = await pb.collection('material_pieces').getFullList(
          filter: 'purchase_item != ""',
        );
        for (final p in pieces) {
          final pid = _relationId(p.data['purchase_item']) ?? '';
          if (pid.isEmpty || !remainingByItem.containsKey(pid)) continue;
          remainingByItem[pid] = remainingByItem[pid]! - 1;
        }
      } catch (_) {
        // Pieces collection missing — treat all eligible lines as pending.
      }

      final materialIds = <String>{};
      for (final entry in remainingByItem.entries) {
        if (entry.value <= 0) continue;
        final mid = materialByItem[entry.key];
        if (mid != null && mid.isNotEmpty) materialIds.add(mid);
      }
      return materialIds;
    } catch (e) {
      print('Error getting materials pending receive stock: $e');
      return {};
    }
  }

  /// Heat/lot strings keyed by material id (for Material list search).
  Future<Map<String, List<String>>> getMaterialHeatLotsByMaterialId() async {
    try {
      final records = await pb.collection('purchase_items').getFullList(
        filter: 'line_type = "material" && heat_lot != ""',
      );
      final map = <String, List<String>>{};
      for (final r in records) {
        final mid = r.data['material']?.toString() ?? '';
        final lot = (r.data['heat_lot'] ?? '').toString().trim();
        if (mid.isEmpty || lot.isEmpty) continue;
        final list = map.putIfAbsent(mid, () => <String>[]);
        final exists = list.any((x) => x.toLowerCase() == lot.toLowerCase());
        if (!exists) list.add(lot);
      }
      return map;
    } catch (e) {
      print('Error getting material heat lots: $e');
      rethrow;
    }
  }

  /// Sticker / label codes keyed by material id (for Material list search).
  /// Includes full stored codes and the shortened sticker form (`P-W83EX` → `PW83E`).
  Future<Map<String, List<String>>> getMaterialLabelCodesByMaterialId() async {
    try {
      final records = await pb.collection('material_pieces').getFullList(
        filter: 'label_code != ""',
      );
      final map = <String, List<String>>{};
      for (final r in records) {
        final mid = r.data['material']?.toString() ?? '';
        final code = (r.data['label_code'] ?? '').toString().trim();
        if (mid.isEmpty || code.isEmpty) continue;
        final list = map.putIfAbsent(mid, () => <String>[]);
        void add(String value) {
          final t = value.trim();
          if (t.isEmpty) return;
          final exists = list.any((x) => x.toLowerCase() == t.toLowerCase());
          if (!exists) list.add(t);
        }

        final bare = code.replaceAll('-', '');
        add(code);
        add(bare);
        // Same shorten as materialLabelCodeForSticker (avoid UI import cycle).
        if (bare.length > 2) add(bare.substring(0, bare.length - 1));
      }
      return map;
    } catch (e) {
      print('Error getting material label codes: $e');
      rethrow;
    }
  }

  /// Material purchase lines that have a heat/lot (for job lot picker).
  Future<List<dynamic>> getMaterialLotsForPicker() async {
    try {
      return await pb.collection('purchase_items').getFullList(
        filter: 'line_type = "material" && heat_lot != ""',
        expand: 'material,purchase,purchase.supplier',
        sort: '-purchase.purchase_date',
      );
    } catch (e) {
      print('Error getting material lots for picker: $e');
      rethrow;
    }
  }

  Future<dynamic> getPurchaseItem(String id) async {
    try {
      return await pb.collection('purchase_items').getOne(
        id,
        expand: 'material,purchase,purchase.supplier',
      );
    } catch (e) {
      print('Error getting purchase item: $e');
      rethrow;
    }
  }

  Future<dynamic> createPurchaseItem({
    required String purchaseId,
    String? toolId,
    String? materialId,
    required num quantity,
    double? unitCost,
    String lineType = 'item',
    String? description,
    String? heatLot,
    double? lengthIn,
    List<http.MultipartFile>? millCertFiles,
  }) async {
    try {
      final body = <String, dynamic>{
        'purchase': purchaseId,
        'quantity': quantity,
        'line_type': lineType,
      };
      if (toolId != null && toolId.isNotEmpty) body['tool'] = toolId;
      if (materialId != null && materialId.isNotEmpty) {
        body['material'] = materialId;
      }
      if (unitCost != null) body['unit_cost'] = unitCost;
      if (description != null && description.isNotEmpty) {
        body['description'] = description;
      }
      if (heatLot != null && heatLot.isNotEmpty) body['heat_lot'] = heatLot;
      if (lengthIn != null && lengthIn > 0) body['length_in'] = lengthIn;
      if (millCertFiles != null && millCertFiles.isNotEmpty) {
        return await pb.collection('purchase_items').create(
          body: body,
          files: millCertFiles,
        );
      }
      return await pb.collection('purchase_items').create(body: body);
    } catch (e) {
      print('Error creating purchase item: $e');
      rethrow;
    }
  }

  /// Download a file field from a record (used when re-saving purchase lines).
  Future<List<int>> downloadRecordFile(dynamic record, String filename) async {
    final url = pb.files.getUrl(record, filename);
    final headers = <String, String>{};
    final token = pb.authStore.token;
    if (token.isNotEmpty) {
      headers['Authorization'] = token;
    }
    final response = await http.get(url, headers: headers);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        'Failed to download $filename (${response.statusCode})',
      );
    }
    return response.bodyBytes;
  }

  Future<void> deletePurchaseItem(String id) async {
    try {
      await pb.collection('purchase_items').delete(id);
    } catch (e) {
      print('Error deleting purchase item: $e');
      rethrow;
    }
  }

  // ============================================================================
  // MATERIALS CATALOG
  // ============================================================================

  Future<List<dynamic>> getMaterials() async {
    try {
      return await pb.collection('materials').getFullList(
        sort: 'grade,form,size_label',
      );
    } catch (e) {
      print('Error getting materials: $e');
      rethrow;
    }
  }

  Future<dynamic> createMaterial({
    required String grade,
    required String form,
    required String sizeLabel,
    String unit = 'ea',
    String? notes,
  }) async {
    try {
      final body = <String, dynamic>{
        'grade': grade.trim(),
        'form': form.trim(),
        'size_label': formatMaterialSizeForLabel(sizeLabel),
        'unit': unit.trim().isEmpty ? 'ea' : unit.trim(),
      };
      if (notes != null && notes.trim().isNotEmpty) {
        body['notes'] = notes.trim();
      }
      return await pb.collection('materials').create(body: body);
    } catch (e) {
      print('Error creating material: $e');
      rethrow;
    }
  }

  Future<dynamic> updateMaterial(
    String id, {
    required String grade,
    required String form,
    required String sizeLabel,
    String unit = 'ea',
    String? notes,
  }) async {
    try {
      final body = <String, dynamic>{
        'grade': grade.trim(),
        'form': form.trim(),
        'size_label': formatMaterialSizeForLabel(sizeLabel),
        'unit': unit.trim().isEmpty ? 'ea' : unit.trim(),
        'notes': (notes == null || notes.trim().isEmpty) ? '' : notes.trim(),
      };
      return await pb.collection('materials').update(id, body: body);
    } catch (e) {
      print('Error updating material: $e');
      rethrow;
    }
  }

  Future<void> deleteMaterial(String id) async {
    try {
      await pb.collection('materials').delete(id);
    } catch (e) {
      print('Error deleting material: $e');
      rethrow;
    }
  }

  /// Counts of records that still point at [materialId] (for merge preview).
  Future<MaterialMergePreview> previewMaterialMerge(String materialId) async {
    final purchases = await getPurchaseItemsByMaterial(materialId);
    var pieces = 0;
    try {
      pieces = (await getMaterialPiecesForMaterial(materialId)).length;
    } catch (_) {}
    final quotes = await _countByFilter(
      'quote_line_items',
      'material = "$materialId"',
    );
    final drafts = await _countByFilter(
      'purchase_draft_lines',
      'matched_material = "$materialId"',
    );
    final proposals = await _countByFilter(
      'material_proposals',
      'created_material = "$materialId"',
    );
    return MaterialMergePreview(
      purchaseLines: purchases.length,
      pieces: pieces,
      quoteLines: quotes,
      draftLines: drafts,
      proposals: proposals,
    );
  }

  Future<int> _countByFilter(String collection, String filter) async {
    try {
      final list = await pb.collection(collection).getFullList(filter: filter);
      return list.length;
    } catch (_) {
      return 0;
    }
  }

  /// Retarget every link from [sourceId] onto [survivorId], then delete source.
  ///
  /// When [inferLengthFromSize] is true, purchase lines missing `length_in`
  /// get the trailing length from the source catalog size (e.g. `3×6×60` → 60).
  /// When [stripSurvivorSizeLength] is true and survivor size still embeds a
  /// bar length, fill survivor purchase lines missing Length from that trailing
  /// number first, then rewrite survivor `size_label` to cross-section only.
  Future<MaterialMergeResult> mergeMaterials({
    required String sourceId,
    required String survivorId,
    bool inferLengthFromSize = true,
    bool stripSurvivorSizeLength = true,
  }) async {
    if (sourceId.trim().isEmpty || survivorId.trim().isEmpty) {
      throw ArgumentError('source and survivor are required');
    }
    if (sourceId == survivorId) {
      throw ArgumentError('Pick a different material to merge into');
    }

    final sourceRec = await pb.collection('materials').getOne(sourceId);
    final survivorRec = await pb.collection('materials').getOne(survivorId);
    final source = ShopMaterial.fromRecord(sourceRec);
    final survivor = ShopMaterial.fromRecord(survivorRec);

    final inferredLen =
        inferLengthFromSize ? barLengthFromSizeLabel(source.sizeLabel) : null;
    final survivorLen = barLengthFromSizeLabel(survivor.sizeLabel);

    var purchaseLines = 0;
    var lengthsFilled = 0;
    final purchaseRecs = await getPurchaseItemsByMaterial(sourceId);
    for (final r in purchaseRecs) {
      final body = <String, dynamic>{'material': survivorId};
      if (inferredLen != null && inferredLen > 0) {
        final existing = r.data['length_in'];
        final existingNum = existing is num
            ? existing.toDouble()
            : double.tryParse('$existing');
        if (existingNum == null || existingNum <= 0) {
          body['length_in'] = inferredLen;
          lengthsFilled++;
        }
      }
      await pb.collection('purchase_items').update(r.id as String, body: body);
      purchaseLines++;
    }

    var pieces = 0;
    try {
      final pieceRecs = await getMaterialPiecesForMaterial(sourceId);
      for (final p in pieceRecs) {
        await pb.collection('material_pieces').update(
          p.id,
          body: {'material': survivorId},
        );
        pieces++;
      }
    } catch (e) {
      print('mergeMaterials: pieces skipped: $e');
    }

    final quoteLines = await _retargetFilter(
      'quote_line_items',
      'material = "$sourceId"',
      {'material': survivorId},
    );
    final draftLines = await _retargetFilter(
      'purchase_draft_lines',
      'matched_material = "$sourceId"',
      {'matched_material': survivorId},
    );
    final proposals = await _retargetFilter(
      'material_proposals',
      'created_material = "$sourceId"',
      {'created_material': survivorId},
    );

    // Plate blanks keep full size on the catalog — never strip on merge.
    final doStrip =
        stripSurvivorSizeLength && !catalogStoresBlankLength(survivor.form);

    var survivorSizeUpdated = false;
    if (doStrip) {
      // Preserve trailing length on survivor purchases before dropping it
      // from the catalog size (e.g. 3×6×23 → Length 23, size 3×6).
      if (survivorLen != null && survivorLen > 0) {
        lengthsFilled += await fillMissingPurchaseLengths(
          survivorId,
          survivorLen,
        );
      }
      final stripped = stripTrailingLengthFromSizeLabel(survivor.sizeLabel);
      if (stripped != null) {
        final canonical = formatMaterialSizeForLabel(stripped);
        if (canonical != survivor.sizeLabel.trim()) {
          await pb.collection('materials').update(
            survivorId,
            body: {'size_label': canonical},
          );
          survivorSizeUpdated = true;
        }
      }
    }

    // Keep grain / cert notes from the row being deleted.
    final mergedNotes = _mergeMaterialNotes(
      survivor.notes,
      source.notes,
    );
    if (mergedNotes != null &&
        mergedNotes != (survivor.notes ?? '').trim()) {
      await pb.collection('materials').update(
        survivorId,
        body: {'notes': mergedNotes},
      );
    }

    await pb.collection('materials').delete(sourceId);

    return MaterialMergeResult(
      survivorId: survivorId,
      purchaseLines: purchaseLines,
      lengthsFilled: lengthsFilled,
      pieces: pieces,
      quoteLines: quoteLines,
      draftLines: draftLines,
      proposals: proposals,
      survivorSizeUpdated: survivorSizeUpdated,
      inferredLengthIn: inferredLen,
    );
  }

  /// Append [sourceNotes] onto [survivorNotes] when not already present.
  String? _mergeMaterialNotes(String? survivorNotes, String? sourceNotes) {
    final surv = (survivorNotes ?? '').trim();
    final src = (sourceNotes ?? '').trim();
    if (src.isEmpty) return surv.isEmpty ? null : surv;
    if (surv.isEmpty) return src;
    if (surv.toLowerCase().contains(src.toLowerCase())) return surv;
    if (src.toLowerCase().contains(surv.toLowerCase())) return src;
    return '$surv\n\n$src';
  }

  /// Set [lengthIn] on material purchase lines that have no `length_in` yet.
  Future<int> fillMissingPurchaseLengths(
    String materialId,
    double lengthIn,
  ) async {
    if (lengthIn <= 0) return 0;
    var filled = 0;
    final lines = await getPurchaseItemsByMaterial(materialId);
    for (final r in lines) {
      final existing = r.data['length_in'];
      final existingNum = existing is num
          ? existing.toDouble()
          : double.tryParse('$existing');
      if (existingNum != null && existingNum > 0) continue;
      await pb.collection('purchase_items').update(
        r.id as String,
        body: {'length_in': lengthIn},
      );
      filled++;
    }
    return filled;
  }

  Future<int> _retargetFilter(
    String collection,
    String filter,
    Map<String, dynamic> body,
  ) async {
    try {
      final list = await pb.collection(collection).getFullList(filter: filter);
      for (final r in list) {
        await pb.collection(collection).update(r.id as String, body: body);
      }
      return list.length;
    } catch (e) {
      print('mergeMaterials: $collection skipped: $e');
      return 0;
    }
  }

  // ============================================================================
  // MATERIAL PIECES (shelf stock)
  // ============================================================================

  /// No I, O, 0 or 1: they get misread when typed in from a sticker.
  static const _labelCodeAlphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
  static final _labelCodeRandom = Random.secure();

  String _randomMaterialLabelCode() {
    final tail = List.generate(
      5,
      (_) => _labelCodeAlphabet[
          _labelCodeRandom.nextInt(_labelCodeAlphabet.length)],
    ).join();
    return 'P-$tail';
  }

  /// The sticker prints `P` + the first four characters, so uniqueness is
  /// checked on that prefix rather than the full stored code.
  Future<String> _newMaterialLabelCode() async {
    for (var attempt = 0; attempt < 8; attempt++) {
      final code = _randomMaterialLabelCode();
      final stickerPrefix = code.substring(0, code.length - 1);
      try {
        final clash = await pb.collection('material_pieces').getList(
              page: 1,
              perPage: 1,
              filter: 'label_code ~ "$stickerPrefix%"',
            );
        if (clash.items.isEmpty) return code;
      } catch (_) {
        return code;
      }
    }
    return _randomMaterialLabelCode();
  }

  Future<List<dynamic>> getMaterialPiecesForMaterial(
    String materialId, {
    bool onShelfOnly = false,
  }) async {
    try {
      final filter = onShelfOnly
          ? 'material = "$materialId" && status = "on_shelf"'
          : 'material = "$materialId"';
      return await pb.collection('material_pieces').getFullList(
        filter: filter,
        sort: '-length_in,label_code',
      );
    } catch (e) {
      print('Error getting material pieces: $e');
      rethrow;
    }
  }

  /// Material IDs that currently have at least one on-shelf piece with length.
  Future<Set<String>> getOnShelfMaterialIds() async {
    try {
      final records = await pb.collection('material_pieces').getFullList(
        filter: 'status = "on_shelf" && length_in > 0',
      );
      final ids = <String>{};
      for (final r in records) {
        final mid = r.data['material']?.toString() ?? '';
        if (mid.isNotEmpty) ids.add(mid);
      }
      return ids;
    } catch (e) {
      print('Error getting on-shelf material ids: $e');
      rethrow;
    }
  }

  /// On-shelf pieces with catalog material expand (for quote Find on shelf).
  Future<List<({MaterialPiece piece, ShopMaterial material})>>
      getOnShelfPiecesExpanded() async {
    try {
      final records = await pb.collection('material_pieces').getFullList(
        filter: 'status = "on_shelf" && length_in > 0',
        expand: 'material',
        sort: '-length_in',
      );
      final out = <({MaterialPiece piece, ShopMaterial material})>[];
      for (final r in records) {
        final piece = MaterialPiece.fromRecord(r);
        ShopMaterial? material;
        try {
          // Cast through dynamic: PB expand values are List<RecordModel>?.
          final dynamic expanded = r.expand?['material'];
          final dynamic matRec = (expanded is List && expanded.isNotEmpty)
              ? expanded.first
              : expanded;
          if (matRec != null) {
            material = ShopMaterial.fromRecord(matRec);
          }
        } catch (_) {}
        if (material == null && piece.materialId.isNotEmpty) {
          try {
            final matRec = await pb.collection('materials').getOne(piece.materialId);
            material = ShopMaterial.fromRecord(matRec);
          } catch (_) {}
        }
        if (material == null) continue;
        out.add((piece: piece, material: material));
      }
      return out;
    } catch (e) {
      print('Error getting on-shelf pieces expanded: $e');
      rethrow;
    }
  }

  /// Create [quantity] on-shelf pieces from a purchase line (receive to stock).
  Future<List<dynamic>> receivePurchaseItemToStock({
    required String materialId,
    required String purchaseItemId,
    required double lengthIn,
    required int quantity,
    String? heatLot,
    String? locationNote,
    String? notes,
  }) async {
    if (quantity <= 0) {
      throw ArgumentError('quantity must be greater than zero');
    }
    if (lengthIn <= 0) {
      throw ArgumentError('length must be greater than zero');
    }
    final created = <dynamic>[];
    for (var i = 0; i < quantity; i++) {
      created.add(
        await createMaterialPiece(
          materialId: materialId,
          lengthIn: lengthIn,
          source: 'purchase',
          heatLot: heatLot,
          locationNote: locationNote,
          purchaseItemId: purchaseItemId,
          notes: notes,
        ),
      );
    }
    return created;
  }

  Future<dynamic> createMaterialPiece({
    required String materialId,
    required double lengthIn,
    String source = 'legacy',
    String? locationNote,
    String? heatLot,
    String? purchaseItemId,
    String? notes,
    String? labelCode,
  }) async {
    try {
      final code = (labelCode != null && labelCode.trim().isNotEmpty)
          ? labelCode.trim().toUpperCase()
          : await _newMaterialLabelCode();
      final body = <String, dynamic>{
        'material': materialId,
        'label_code': code,
        'length_in': lengthIn,
        'original_length_in': lengthIn,
        'status': 'on_shelf',
        'source': source,
      };
      if (locationNote != null && locationNote.trim().isNotEmpty) {
        body['location_note'] = locationNote.trim();
      }
      if (heatLot != null && heatLot.trim().isNotEmpty) {
        body['heat_lot'] = heatLot.trim();
      }
      if (purchaseItemId != null && purchaseItemId.trim().isNotEmpty) {
        body['purchase_item'] = purchaseItemId.trim();
      }
      if (notes != null && notes.trim().isNotEmpty) {
        body['notes'] = notes.trim();
      }
      final created = await pb.collection('material_pieces').create(body: body);
      await _recordMaterialEvent(
        pieceId: created.id,
        eventType: 'intake',
        lengthBefore: lengthIn,
        lengthAfter: lengthIn,
        notes: notes,
      );
      return created;
    } catch (e) {
      print('Error creating material piece: $e');
      rethrow;
    }
  }

  /// Update an on-shelf piece (length / location / heat / notes). Logs `adjust` when length changes.
  Future<dynamic> updateMaterialPiece({
    required String pieceId,
    required double lengthIn,
    String? locationNote,
    String? heatLot,
    String? notes,
  }) async {
    try {
      if (lengthIn <= 0) {
        throw Exception('Length must be greater than zero');
      }
      final current = await pb.collection('material_pieces').getOne(pieceId);
      final data = current.data as Map<String, dynamic>? ?? {};
      final before = (data['length_in'] as num?)?.toDouble() ?? 0;
      final body = <String, dynamic>{
        'length_in': lengthIn,
        'status': 'on_shelf',
        'location_note': (locationNote ?? '').trim(),
        'heat_lot': (heatLot ?? '').trim(),
        'notes': (notes ?? '').trim(),
      };
      final updated = await pb.collection('material_pieces').update(
        pieceId,
        body: body,
      );
      if ((before - lengthIn).abs() > 0.0005) {
        await _recordMaterialEvent(
          pieceId: pieceId,
          eventType: 'adjust',
          lengthBefore: before,
          lengthAfter: lengthIn,
          notes: notes,
        );
      }
      return updated;
    } catch (e) {
      print('Error updating material piece: $e');
      rethrow;
    }
  }

  /// Cuts [quantity] pieces of [cutLengthIn] from a shelf piece.
  ///
  /// Each cut also consumes [kerfIn] (saw blade width), except that a final
  /// cut that runs to the end of the bar needs no kerf. When [scrapRemainder]
  /// is true, whatever is left is logged as scrap instead of staying on shelf.
  Future<dynamic> cutMaterialPiece({
    required String pieceId,
    required double cutLengthIn,
    int quantity = 1,
    double kerfIn = 0,
    String? jobId,
    String? jobRef,
    String? notes,
    bool scrapRemainder = false,
  }) async {
    try {
      final current = await pb.collection('material_pieces').getOne(pieceId);
      final data = current.data as Map<String, dynamic>? ?? {};
      final before = (data['length_in'] as num?)?.toDouble() ?? 0;
      if (cutLengthIn <= 0) {
        throw Exception('Cut length must be greater than zero');
      }
      if (quantity < 1) {
        throw Exception('Quantity must be at least 1');
      }
      final result = MaterialCutPlan.compute(
        onShelfIn: before,
        cutLengthIn: cutLengthIn,
        quantity: quantity,
        kerfIn: kerfIn,
      );
      if (!result.fits) {
        throw Exception(
          'Needs ${formatInchesValue(result.usedIn)} in but only '
          '${formatInchesValue(before)} in is on the shelf',
        );
      }
      final remaining = result.remainingIn;
      final depleted = remaining <= 0.001;
      final scrapLeft = scrapRemainder && !depleted;
      // PocketBase required number fields reject 0 as "blank" — omit length_in when depleted.
      final body = <String, dynamic>{
        'status': depleted ? 'depleted' : (scrapLeft ? 'scrap' : 'on_shelf'),
        if (!depleted) 'length_in': remaining,
      };
      final updated = await pb.collection('material_pieces').update(
        pieceId,
        body: body,
      );
      await _recordMaterialEvent(
        pieceId: pieceId,
        eventType: 'cut',
        lengthBefore: before,
        lengthAfter: depleted ? 0 : remaining,
        cutLength: cutLengthIn,
        quantity: quantity,
        kerfIn: kerfIn,
        jobId: jobId,
        jobRef: jobRef,
        notes: notes,
      );
      if (scrapLeft) {
        await _recordMaterialEvent(
          pieceId: pieceId,
          eventType: 'scrap',
          lengthBefore: remaining,
          lengthAfter: 0,
          jobId: jobId,
          notes: 'Leftover after cut',
        );
      }
      if (jobId != null && jobId.isNotEmpty) {
        await _linkJobToPiecePurchase(
          jobId: jobId,
          purchaseItemId: (data['purchase_item'] ?? '').toString(),
          heatLot: (data['heat_lot'] ?? '').toString(),
        );
      }
      return updated;
    } catch (e) {
      print('Error cutting material piece: $e');
      rethrow;
    }
  }

  /// Fills the job's material lot (purchase line → mill certs) from the piece
  /// that was cut for it. Never overwrites a lot already chosen on the job.
  Future<void> _linkJobToPiecePurchase({
    required String jobId,
    required String purchaseItemId,
    String heatLot = '',
  }) async {
    if (purchaseItemId.trim().isEmpty) return;
    try {
      final job = await pb.collection('jobs').getOne(jobId);
      final existing =
          (job.data['material_purchase_item'] ?? '').toString().trim();
      if (existing.isNotEmpty) return;
      final existingLot = (job.data['material_lot'] ?? '').toString().trim();
      await pb.collection('jobs').update(
        jobId,
        body: {
          'material_purchase_item': purchaseItemId.trim(),
          if (existingLot.isEmpty && heatLot.trim().isNotEmpty)
            'material_lot': heatLot.trim(),
        },
      );
    } catch (e) {
      print('Warning: could not link job $jobId to material lot: $e');
    }
  }

  /// Jobs you can cut material for: planning or in progress, with customer.
  Future<List<dynamic>> getOpenJobsForMaterial() async {
    try {
      return await pb.collection('jobs').getFullList(
        filter: 'status = "planning" || status = "in_progress"',
        sort: '-updated',
        expand: 'customer',
      );
    } catch (e) {
      print('Error getting open jobs: $e');
      rethrow;
    }
  }

  /// Material cut for a job (newest first), with piece + material expanded.
  Future<List<dynamic>> getMaterialEventsForJob(String jobId) async {
    return _listMaterialEvents(
      filter: 'job = "$jobId"',
      expand: 'piece,piece.material',
    );
  }

  Future<void> scrapMaterialPiece(String pieceId, {String? notes}) async {
    try {
      final current = await pb.collection('material_pieces').getOne(pieceId);
      final data = current.data as Map<String, dynamic>? ?? {};
      final before = (data['length_in'] as num?)?.toDouble() ?? 0;
      // Keep length_in as-is: PB rejects 0 on required numbers; status removes it from shelf.
      await pb.collection('material_pieces').update(
        pieceId,
        body: {
          'status': 'scrap',
        },
      );
      await _recordMaterialEvent(
        pieceId: pieceId,
        eventType: 'scrap',
        lengthBefore: before,
        lengthAfter: 0,
        notes: notes,
      );
    } catch (e) {
      print('Error scrapping material piece: $e');
      rethrow;
    }
  }

  /// Writes a material_events row. Never throws — piece ops must still succeed.
  /// Returns an error message when logging failed (for optional UI snackbars).
  Future<String?> _recordMaterialEvent({
    required String pieceId,
    required String eventType,
    double? lengthBefore,
    double? lengthAfter,
    double? cutLength,
    int? quantity,
    double? kerfIn,
    String? jobId,
    String? jobRef,
    String? notes,
  }) async {
    try {
      final email = pb.authStore.record?.getStringValue('email') ?? '';
      final name = pb.authStore.record?.getStringValue('name').trim() ?? '';
      final body = <String, dynamic>{
        'piece': pieceId,
        'event_type': eventType,
        // Avoid sending literal 0 on number fields — some PB setups treat it as blank.
        if (lengthBefore != null && lengthBefore > 0)
          'length_before': lengthBefore,
        if (lengthAfter != null && lengthAfter > 0) 'length_after': lengthAfter,
        if (cutLength != null && cutLength > 0) 'cut_length': cutLength,
        if (quantity != null && quantity > 0) 'quantity': quantity,
        if (kerfIn != null && kerfIn > 0) 'kerf_in': kerfIn,
        if (jobId != null && jobId.trim().isNotEmpty) 'job': jobId.trim(),
        if (jobRef != null && jobRef.trim().isNotEmpty) 'job_ref': jobRef.trim(),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        if (email.isNotEmpty) 'created_by_email': email,
        if (name.isNotEmpty) 'created_by_name': name,
      };
      try {
        await pb.collection('material_events').create(body: body);
      } catch (e) {
        // Keep the cut in History even if the job link is rejected.
        if (!body.containsKey('job')) rethrow;
        print('material_events job link rejected, saving without it: $e');
        body.remove('job');
        await pb.collection('material_events').create(body: body);
      }
      return null;
    } catch (e) {
      print('Warning: $eventType event not recorded for $pieceId: $e');
      return '$e';
    }
  }

  Future<List<dynamic>> getMaterialEventsForPiece(String pieceId) async {
    try {
      return await _listMaterialEvents(
        filter: 'piece = "$pieceId"',
        expand: 'piece',
      );
    } catch (e) {
      print('Error getting material events: $e');
      rethrow;
    }
  }

  /// True when `material_events` is listable (migration applied).
  Future<bool> materialEventsCollectionAvailable() async {
    return (await materialEventsUnavailableReason()) == null;
  }

  static bool _looksLikeMissingCollection(String raw, {String? status}) {
    final s = raw.toLowerCase();
    if (status == '404') return true;
    return s.contains('missing collection') ||
        s.contains("collection 'material_events' not found") ||
        s.contains('collection not found') ||
        s.contains("couldn't find the collection") ||
        (s.contains('material_events') && s.contains('not found'));
  }

  String _formatPbError(Object e) {
    final s = '$e';
    final msgMatch = RegExp(r'message:\s*([^,}]+)').firstMatch(s);
    final statusMatch = RegExp(r'statusCode:\s*(\d+)').firstMatch(s);
    final status = statusMatch?.group(1);
    final msg = msgMatch?.group(1)?.trim();
    if (status != null && msg != null) return 'HTTP $status — $msg';
    if (s.length <= 180) return s;
    return '${s.substring(0, 180)}…';
  }

  /// Null if listable; otherwise a short reason (for History UI).
  Future<String?> materialEventsUnavailableReason() async {
    try {
      await pb.collection('material_events').getList(page: 1, perPage: 1);
      return null;
    } catch (e) {
      print('material_events not available: $e');
      return _formatPbError(e);
    }
  }

  String _pieceIdFromEventData(dynamic raw) {
    if (raw == null) return '';
    if (raw is String) return raw;
    if (raw is Map) return (raw['id'] ?? '').toString();
    try {
      // Expanded relation record
      final id = raw.id;
      if (id != null) return id.toString();
    } catch (_) {}
    return raw.toString();
  }

  /// List material_events with resilient sort/expand.
  /// PB returns HTTP 400 on sort=-created when AutodateFields are missing
  /// (fixed by migration 1776840000_material_events_autodate.js).
  Future<List<dynamic>> _listMaterialEvents({
    String? filter,
    String? expand,
  }) async {
    Object? lastError;
    // Prefer created; fall back when autodate migration is not applied yet.
    final sorts = <String?>['-created', '-id', null];
    final expands = expand == null ? <String?>[null] : <String?>[expand, null];
    for (final sort in sorts) {
      for (final exp in expands) {
        try {
          return await pb.collection('material_events').getFullList(
            filter: filter,
            sort: sort,
            expand: exp,
          );
        } catch (e) {
          lastError = e;
          print(
            'material_events list failed filter=$filter sort=$sort expand=$exp: $e',
          );
        }
      }
    }
    throw lastError ?? StateError('Error listing material_events');
  }

  /// Events for every piece of a catalog material (incoming/outgoing timeline).
  Future<List<dynamic>> getMaterialEventsForMaterial(String materialId) async {
    final unavailable = await materialEventsUnavailableReason();
    if (unavailable != null) {
      final statusMatch =
          RegExp(r'HTTP (\d+)').firstMatch(unavailable)?.group(1);
      if (_looksLikeMissingCollection(unavailable, status: statusMatch)) {
        throw StateError(
          'material_events collection missing — apply '
          '1776820000_material_events_create.js on CT 105 ($unavailable)',
        );
      }
      throw StateError('material_events not readable ($unavailable)');
    }
    final pieces = await getMaterialPiecesForMaterial(materialId);
    final ids =
        pieces.map((p) => p.id.toString()).where((id) => id.isNotEmpty).toSet();
    if (ids.isEmpty) return [];

    // Preferred: nested relation filter (one request).
    try {
      return await _listMaterialEvents(
        filter: 'piece.material = "$materialId"',
        expand: 'piece',
      );
    } catch (e) {
      print('piece.material filter failed, falling back: $e');
    }

    // Fallback: load events and keep those whose piece belongs to this material.
    try {
      final all = await _listMaterialEvents(expand: 'piece');
      return all.where((rec) {
        final data = rec.data as Map<String, dynamic>? ?? {};
        final pid = _pieceIdFromEventData(data['piece']);
        return ids.contains(pid);
      }).toList();
    } catch (e) {
      print('Error listing material_events: $e');
      rethrow;
    }
  }

  Future<dynamic> uploadPurchaseAttachments(
    String purchaseId,
    List<http.MultipartFile> files,
  ) async {
    try {
      return await pb.collection('purchases').update(purchaseId, files: files);
    } catch (e) {
      print('Error uploading purchase attachments: $e');
      rethrow;
    }
  }

  Future<dynamic> removePurchaseAttachment(
    String purchaseId,
    String filename,
  ) async {
    try {
      return await pb.collection('purchases').update(
        purchaseId,
        body: {
          'attachments-': [filename],
        },
      );
    } catch (e) {
      print('Error removing purchase attachment: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getMaintenanceMachines() async {
    try {
      return await pb.collection('maintenance_machines').getFullList(
        sort: 'sort_order,name',
      );
    } catch (e) {
      print('Error getting maintenance machines: $e');
      rethrow;
    }
  }

  Future<dynamic> createMaintenanceMachine({
    required String name,
    int? sortOrder,
  }) async {
    try {
      return await pb.collection('maintenance_machines').create(body: {
        'name': name.trim(),
        if (sortOrder != null) 'sort_order': sortOrder,
      });
    } catch (e) {
      print('Error creating maintenance machine: $e');
      rethrow;
    }
  }

  Future<void> updateMaintenanceMachine({
    required String id,
    required String name,
    int? sortOrder,
  }) async {
    try {
      await pb.collection('maintenance_machines').update(id, body: {
        'name': name.trim(),
        if (sortOrder != null) 'sort_order': sortOrder,
      });
    } catch (e) {
      print('Error updating maintenance machine: $e');
      rethrow;
    }
  }

  Future<void> deleteMaintenanceMachine(String id) async {
    try {
      await pb.collection('maintenance_machines').delete(id);
    } catch (e) {
      print('Error deleting maintenance machine: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getMaintenanceRecords() async {
    try {
      // Sort by completed_date only — multi-field sorts including -created
      // returned 400 on the live shop PB build.
      return await pb.collection('maintenance_records').getFullList(
        sort: '-completed_date',
        expand: 'machine',
      );
    } catch (e) {
      print('Error getting maintenance records: $e');
      rethrow;
    }
  }

  Future<dynamic> createMaintenanceRecord({
    required String name,
    required String machineId,
    String? completedDate,
    String? note,
    String? updatedByEmail,
    String? scheduleId,
    List<http.MultipartFile>? photoFiles,
  }) async {
    try {
      final body = <String, dynamic>{
        'name': name.trim(),
        'machine': machineId,
        if (completedDate != null && completedDate.isNotEmpty)
          'completed_date': completedDate,
        if (note != null) 'note': note,
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
        if (scheduleId != null && scheduleId.isNotEmpty) 'schedule': scheduleId,
      };
      if (photoFiles != null && photoFiles.isNotEmpty) {
        return await pb.collection('maintenance_records').create(
          body: body,
          files: photoFiles,
        );
      }
      return await pb.collection('maintenance_records').create(body: body);
    } catch (e) {
      print('Error creating maintenance record: $e');
      rethrow;
    }
  }

  Future<void> updateMaintenanceRecord({
    required String id,
    required String name,
    required String machineId,
    String? completedDate,
    String? note,
    String? updatedByEmail,
  }) async {
    try {
      await pb.collection('maintenance_records').update(id, body: {
        'name': name.trim(),
        'machine': machineId,
        'completed_date':
            (completedDate != null && completedDate.isNotEmpty) ? completedDate : null,
        'note': note ?? '',
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
      });
    } catch (e) {
      print('Error updating maintenance record: $e');
      rethrow;
    }
  }

  Future<void> deleteMaintenanceRecord(String id) async {
    try {
      await pb.collection('maintenance_records').delete(id);
    } catch (e) {
      print('Error deleting maintenance record: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getMaintenanceSchedules() async {
    try {
      return await pb.collection('maintenance_schedules').getFullList(
        sort: 'next_due_date',
        expand: 'machine',
      );
    } catch (e) {
      print('Error getting maintenance schedules: $e');
      rethrow;
    }
  }

  Future<dynamic> createMaintenanceSchedule({
    required String name,
    required String machineId,
    required int frequencyValue,
    required String frequencyUnit,
    required String nextDueDate,
    String? note,
    int leadDays = 7,
    bool active = true,
    String? updatedByEmail,
    List<http.MultipartFile>? photoFiles,
  }) async {
    try {
      final body = <String, dynamic>{
        'name': name.trim(),
        'machine': machineId,
        'frequency_value': frequencyValue < 1 ? 1 : frequencyValue,
        'frequency_unit': frequencyUnit,
        'next_due_date': nextDueDate,
        'lead_days': leadDays,
        'active': active,
        if (note != null) 'note': note,
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
      };
      if (photoFiles != null && photoFiles.isNotEmpty) {
        return await pb.collection('maintenance_schedules').create(
          body: body,
          files: photoFiles,
        );
      }
      return await pb.collection('maintenance_schedules').create(body: body);
    } catch (e) {
      print('Error creating maintenance schedule: $e');
      rethrow;
    }
  }

  Future<void> updateMaintenanceSchedule({
    required String id,
    required String name,
    required String machineId,
    required int frequencyValue,
    required String frequencyUnit,
    required String nextDueDate,
    String? lastCompletedDate,
    String? note,
    int leadDays = 7,
    bool active = true,
    String? updatedByEmail,
  }) async {
    try {
      await pb.collection('maintenance_schedules').update(id, body: {
        'name': name.trim(),
        'machine': machineId,
        'frequency_value': frequencyValue < 1 ? 1 : frequencyValue,
        'frequency_unit': frequencyUnit,
        'next_due_date': nextDueDate,
        'last_completed_date':
            (lastCompletedDate != null && lastCompletedDate.isNotEmpty)
                ? lastCompletedDate
                : null,
        'lead_days': leadDays,
        'active': active,
        'note': note ?? '',
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
      });
    } catch (e) {
      print('Error updating maintenance schedule: $e');
      rethrow;
    }
  }

  Future<void> deleteMaintenanceSchedule(String id) async {
    try {
      await pb.collection('maintenance_schedules').delete(id);
    } catch (e) {
      print('Error deleting maintenance schedule: $e');
      rethrow;
    }
  }

  /// Log a completion and advance [next_due_date] from the completed date.
  Future<void> completeMaintenanceSchedule({
    required String scheduleId,
    required String name,
    required String machineId,
    required int frequencyValue,
    required String frequencyUnit,
    required String completedDate,
    String? note,
    int leadDays = 7,
    bool active = true,
    String? updatedByEmail,
    List<http.MultipartFile>? photoFiles,
  }) async {
    try {
      await createMaintenanceRecord(
        name: name,
        machineId: machineId,
        completedDate: completedDate,
        note: note,
        updatedByEmail: updatedByEmail,
        scheduleId: scheduleId,
        photoFiles: photoFiles,
      );

      final completed = DateTime.parse(completedDate);
      final from = DateTime(completed.year, completed.month, completed.day);
      final next = _advanceMaintenanceDue(
        from: from,
        frequencyValue: frequencyValue,
        frequencyUnit: frequencyUnit,
      );
      final nextStr =
          '${next.year.toString().padLeft(4, '0')}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';

      await pb.collection('maintenance_schedules').update(scheduleId, body: {
        'last_completed_date': completedDate,
        'next_due_date': nextStr,
        'lead_days': leadDays,
        'active': active,
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
      });
    } catch (e) {
      print('Error completing maintenance schedule: $e');
      rethrow;
    }
  }

  // --- Calibration (Inspection tools) ---

  Future<List<dynamic>> getCalibrationSchedules() async {
    try {
      return await pb.collection('calibration_schedules').getFullList(
        sort: 'next_due_date',
        expand: 'tool',
      );
    } catch (e) {
      print('Error getting calibration schedules: $e');
      rethrow;
    }
  }

  Future<dynamic> getCalibrationScheduleForTool(String toolId) async {
    try {
      final rows = await pb.collection('calibration_schedules').getFullList(
        filter: 'tool = "$toolId"',
        sort: '-updated',
      );
      return rows.isEmpty ? null : rows.first;
    } catch (e) {
      print('Error getting calibration schedule for tool: $e');
      rethrow;
    }
  }

  Future<List<dynamic>> getCalibrationRecordsForTool(String toolId) async {
    try {
      // Sort by completed_date only — multi-field sorts including -created
      // returned 400 on the live shop PB build (same as maintenance_records).
      return await pb.collection('calibration_records').getFullList(
        filter: 'tool = "$toolId"',
        sort: '-completed_date',
      );
    } catch (e) {
      print('Error getting calibration records: $e');
      rethrow;
    }
  }

  Future<dynamic> createCalibrationSchedule({
    required String name,
    required String toolId,
    required int frequencyValue,
    required String frequencyUnit,
    required String nextDueDate,
    String? note,
    int leadDays = 7,
    bool active = true,
    String? updatedByEmail,
  }) async {
    try {
      return await pb.collection('calibration_schedules').create(body: {
        'name': name.trim(),
        'tool': toolId,
        'frequency_value': frequencyValue < 1 ? 1 : frequencyValue,
        'frequency_unit': frequencyUnit,
        'next_due_date': nextDueDate,
        'lead_days': leadDays,
        'active': active,
        if (note != null) 'note': note,
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
      });
    } catch (e) {
      print('Error creating calibration schedule: $e');
      rethrow;
    }
  }

  Future<void> updateCalibrationSchedule({
    required String id,
    required String name,
    required String toolId,
    required int frequencyValue,
    required String frequencyUnit,
    required String nextDueDate,
    String? lastCompletedDate,
    String? note,
    int leadDays = 7,
    bool active = true,
    String? updatedByEmail,
  }) async {
    try {
      await pb.collection('calibration_schedules').update(id, body: {
        'name': name.trim(),
        'tool': toolId,
        'frequency_value': frequencyValue < 1 ? 1 : frequencyValue,
        'frequency_unit': frequencyUnit,
        'next_due_date': nextDueDate,
        'last_completed_date':
            (lastCompletedDate != null && lastCompletedDate.isNotEmpty)
                ? lastCompletedDate
                : null,
        'lead_days': leadDays,
        'active': active,
        'note': note ?? '',
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
      });
    } catch (e) {
      print('Error updating calibration schedule: $e');
      rethrow;
    }
  }

  Future<void> deleteCalibrationSchedule(String id) async {
    try {
      await pb.collection('calibration_schedules').delete(id);
    } catch (e) {
      print('Error deleting calibration schedule: $e');
      rethrow;
    }
  }

  Future<dynamic> createCalibrationRecord({
    required String name,
    required String toolId,
    String? completedDate,
    String? note,
    String? updatedByEmail,
    String? scheduleId,
    List<http.MultipartFile>? certificateFiles,
  }) async {
    try {
      final body = <String, dynamic>{
        'name': name.trim(),
        'tool': toolId,
        if (completedDate != null && completedDate.isNotEmpty)
          'completed_date': completedDate,
        if (note != null) 'note': note,
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
        if (scheduleId != null && scheduleId.isNotEmpty) 'schedule': scheduleId,
      };
      if (certificateFiles != null && certificateFiles.isNotEmpty) {
        return await pb.collection('calibration_records').create(
          body: body,
          files: certificateFiles,
        );
      }
      return await pb.collection('calibration_records').create(body: body);
    } catch (e) {
      print('Error creating calibration record: $e');
      rethrow;
    }
  }

  Future<void> updateCalibrationRecord({
    required String id,
    required String name,
    required String toolId,
    String? completedDate,
    String? note,
    String? updatedByEmail,
    String? scheduleId,
    List<http.MultipartFile>? certificateFiles,
  }) async {
    try {
      final body = <String, dynamic>{
        'name': name.trim(),
        'tool': toolId,
        'completed_date':
            (completedDate != null && completedDate.isNotEmpty)
                ? completedDate
                : null,
        'note': note ?? '',
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
        if (scheduleId != null && scheduleId.isNotEmpty) 'schedule': scheduleId,
      };
      if (certificateFiles != null && certificateFiles.isNotEmpty) {
        await pb.collection('calibration_records').update(
          id,
          body: body,
          files: certificateFiles,
        );
        return;
      }
      await pb.collection('calibration_records').update(id, body: body);
    } catch (e) {
      print('Error updating calibration record: $e');
      rethrow;
    }
  }

  Future<void> deleteCalibrationRecord(String id) async {
    try {
      await pb.collection('calibration_records').delete(id);
    } catch (e) {
      print('Error deleting calibration record: $e');
      rethrow;
    }
  }

  /// Log a calibration and advance [next_due_date] from the completed date.
  Future<void> completeCalibrationSchedule({
    required String scheduleId,
    required String name,
    required String toolId,
    required int frequencyValue,
    required String frequencyUnit,
    required String completedDate,
    String? note,
    int leadDays = 7,
    bool active = true,
    String? updatedByEmail,
    List<http.MultipartFile>? certificateFiles,
  }) async {
    try {
      await createCalibrationRecord(
        name: name,
        toolId: toolId,
        completedDate: completedDate,
        note: note,
        updatedByEmail: updatedByEmail,
        scheduleId: scheduleId,
        certificateFiles: certificateFiles,
      );

      final completed = DateTime.parse(completedDate);
      final from = DateTime(completed.year, completed.month, completed.day);
      final next = _advanceMaintenanceDue(
        from: from,
        frequencyValue: frequencyValue,
        frequencyUnit: frequencyUnit,
      );
      final nextStr =
          '${next.year.toString().padLeft(4, '0')}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';

      await pb.collection('calibration_schedules').update(scheduleId, body: {
        'last_completed_date': completedDate,
        'next_due_date': nextStr,
        'lead_days': leadDays,
        'active': active,
        if (updatedByEmail != null && updatedByEmail.isNotEmpty)
          'updated_by_email': updatedByEmail,
      });
    } catch (e) {
      print('Error completing calibration schedule: $e');
      rethrow;
    }
  }

  // --- Wiki tables (reusable grids embedded via {{table:id}}) ---

  Future<List<RecordModel>> getWikiTablesForPage(String pageId) async {
    return await pb.collection('wiki_tables').getFullList(
      filter: 'page = "$pageId"',
      sort: 'sort_order,title',
    );
  }

  Future<RecordModel> getWikiTable(String id) async {
    return await pb.collection('wiki_tables').getOne(id);
  }

  Future<RecordModel> createWikiTable({
    required String title,
    required String columnsJson,
    String? pageId,
    int sortOrder = 0,
    String? updatedByEmail,
    String? updatedByName,
  }) async {
    return await pb.collection('wiki_tables').create(body: {
      'title': title,
      'columns_json': columnsJson,
      'sort_order': sortOrder,
      if (pageId != null && pageId.isNotEmpty) 'page': pageId,
      if (updatedByEmail != null) 'updated_by_email': updatedByEmail,
      if (updatedByName != null) 'updated_by_name': updatedByName,
    });
  }

  Future<RecordModel> updateWikiTable(
    String id,
    Map<String, dynamic> body,
  ) async {
    return await pb.collection('wiki_tables').update(id, body: body);
  }

  Future<void> deleteWikiTable(String id) async {
    final rows = await pb.collection('wiki_table_rows').getFullList(
      filter: 'wiki_table = "$id"',
    );
    for (final r in rows) {
      await pb.collection('wiki_table_rows').delete(r.id);
    }
    await pb.collection('wiki_tables').delete(id);
  }

  Future<List<RecordModel>> getWikiTableRows(String tableId) async {
    return await pb.collection('wiki_table_rows').getFullList(
      filter: 'wiki_table = "$tableId"',
      sort: 'sort_order',
    );
  }

  Future<RecordModel> createWikiTableRow({
    required String tableId,
    required String valuesJson,
    int sortOrder = 0,
  }) async {
    return await pb.collection('wiki_table_rows').create(body: {
      'wiki_table': tableId,
      'values_json': valuesJson,
      'sort_order': sortOrder,
    });
  }

  Future<RecordModel> updateWikiTableRow(
    String id,
    Map<String, dynamic> body,
  ) async {
    return await pb.collection('wiki_table_rows').update(id, body: body);
  }

  Future<void> deleteWikiTableRow(String id) async {
    await pb.collection('wiki_table_rows').delete(id);
  }

  DateTime _advanceMaintenanceDue({
    required DateTime from,
    required int frequencyValue,
    required String frequencyUnit,
  }) {
    final n = frequencyValue < 1 ? 1 : frequencyValue;
    switch (frequencyUnit) {
      case 'weeks':
        return from.add(Duration(days: 7 * n));
      case 'months':
        final month = from.month - 1 + n;
        final year = from.year + month ~/ 12;
        final monthNorm = month % 12 + 1;
        final dim = DateTime(year, monthNorm + 1, 0).day;
        final day = from.day > dim ? dim : from.day;
        return DateTime(year, monthNorm, day);
      case 'days':
      default:
        return from.add(Duration(days: n));
    }
  }
  }
