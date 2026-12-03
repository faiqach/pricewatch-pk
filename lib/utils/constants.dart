const String kAppName = 'PriceWatch PK';
const double kDefaultPadding = 16.0;
const double kDefaultBorderRadius = 12.0;

/// Vendor (retail) price this many percent above the official (AMIS wholesale)
/// price is flagged "Overpriced". Retail normally sits 20–40% above wholesale,
/// so a lower threshold would flag almost everything. Keep in sync with
/// OVERPRICED_THRESHOLD_PERCENT in scraper/config.py.
const double kOverpricedThresholdPercent = 40.0;

/// Prices older than this many days get an "Outdated" label.
const int kOutdatedAfterDays = 3;

/// Crops the scraper collects real AMIS prices for. These are the Firestore
/// `crops/{name}` document IDs. Keep in sync with CROPS in scraper/config.py.
const List<String> kTrackedCrops = [
  'Wheat',
  'Rice (Basmati)',
  'Cotton',
  'Sugar',
  'Maize',
  'Onion',
  'Tomato',
  'Potato',
];

/// Tracked crops priced per kg; the rest (grains, cotton) are per 40kg (maund).
const Set<String> kPerKgCrops = {'Sugar', 'Onion', 'Tomato', 'Potato'};

