/// Nav / feature sections that can be toggled per user.
enum AppSection {
  inventory,
  quotes,
  jobs,
  wiki,
  maintenance,
  purchases,
  purchaseOrders,
  materials,
  buyList,
  customers,
  brands,
  suppliers,
  locations,
  settings,
}

extension AppSectionMeta on AppSection {
  /// PocketBase `users.show_*` field name.
  String get fieldName {
    switch (this) {
      case AppSection.inventory:
        return 'show_inventory';
      case AppSection.quotes:
        return 'show_quotes';
      case AppSection.jobs:
        return 'show_jobs';
      case AppSection.wiki:
        return 'show_wiki';
      case AppSection.maintenance:
        return 'show_maintenance';
      case AppSection.purchases:
        return 'show_purchases';
      case AppSection.purchaseOrders:
        return 'show_purchase_orders';
      case AppSection.materials:
        return 'show_materials';
      case AppSection.buyList:
        return 'show_buy_list';
      case AppSection.customers:
        return 'show_customers';
      case AppSection.brands:
        return 'show_brands';
      case AppSection.suppliers:
        return 'show_suppliers';
      case AppSection.locations:
        return 'show_locations';
      case AppSection.settings:
        return 'show_settings';
    }
  }

  String get label {
    switch (this) {
      case AppSection.inventory:
        return 'Inventory';
      case AppSection.quotes:
        return 'Quotes';
      case AppSection.jobs:
        return 'Jobs';
      case AppSection.wiki:
        return 'Wiki';
      case AppSection.maintenance:
        return 'Maintenance';
      case AppSection.purchases:
        return 'Purchases';
      case AppSection.purchaseOrders:
        return 'Purchase Orders';
      case AppSection.materials:
        return 'Material';
      case AppSection.buyList:
        return 'Buy List';
      case AppSection.customers:
        return 'Customers';
      case AppSection.brands:
        return 'Brands';
      case AppSection.suppliers:
        return 'Suppliers';
      case AppSection.locations:
        return 'Locations';
      case AppSection.settings:
        return 'Settings';
    }
  }
}
