// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'YetAnotherBusApp';

  @override
  String get christmasThemeEnabledMessage =>
      'Merry Christmas! The Christmas theme turned on automatically.';

  @override
  String get winterSnowEnabledMessage => 'Winter snow turned on automatically.';

  @override
  String get winterEffectsTurnOff => 'Turn off';

  @override
  String get christmasThemeTitle => 'Christmas theme';

  @override
  String get christmasThemeDescription =>
      'Use pine green and berry red from December 1 to 25.';

  @override
  String get christmasThemeDescriptionCompact => 'Festive colors, Dec 1–25';

  @override
  String get winterSnowTitle => 'Winter snow';

  @override
  String get winterSnowDescription =>
      'Show falling snow on the home screen from December 1 to January 31.';

  @override
  String get winterSnowDescriptionCompact => 'Dec 1–Jan 31';

  @override
  String get personalizationColorChristmasOverride =>
      'Your chosen colors return when the Christmas theme is off.';

  @override
  String get settingsAppearanceDescription =>
      'Language, theme, interface size, home layout and personalization';

  @override
  String get settingsUsageDescription =>
      'Arrival refresh, smart recommendations and preferences';

  @override
  String get settingsUpdatesDescription =>
      'Update channel, automatic checks and app updates';

  @override
  String get settingsHistoryDescription =>
      'Search history, clearing data and privacy policy';

  @override
  String get settingsOnboardingDescription => 'Run the first-time setup again';

  @override
  String get settingsAboutDescription =>
      'Version information, contributors, community and feedback';

  @override
  String get languageDescriptionCompact =>
      'Change the app language immediately.';

  @override
  String get themeModeDescriptionCompact => 'Use light, dark or system theme.';

  @override
  String get mapProviderDescriptionCompact =>
      'Change the base map, keeping the same bus data.';

  @override
  String get wearSyncCategoryDescriptionCompact =>
      'Choose favorites groups to sync to your watch.';

  @override
  String get normalUpdateIntervalDescriptionCompact =>
      'Arrival refresh interval; shorter uses more battery.';

  @override
  String get retryIntervalDescriptionCompact =>
      'Retry after failures; waits at least the normal interval.';

  @override
  String get appUpdateManualCheckDescriptionCompact =>
      'Check the selected channel for a new version.';

  @override
  String get searchHistoryLimitDescriptionCompact =>
      'Keep recent routes; 0 clears and disables history.';

  @override
  String get clearSearchHistoryDescriptionCompact =>
      'Clear recent routes; keep favorites and learning data.';

  @override
  String get clearSmartHistoryDescriptionCompact =>
      'Reset recommendation learning; keep favorites.';

  @override
  String get clearRouteSelectionHistoryDescriptionCompact =>
      'Clear route and stop selections; keep route open counts.';

  @override
  String get termsOfServiceDescriptionCompact =>
      'Read the service rules and terms.';

  @override
  String get privacyPolicyDescriptionCompact =>
      'Read how location, account and usage data are handled.';

  @override
  String get restartOnboardingDescriptionCompact =>
      'Repeat first-time setup; keep favorites and preferences.';

  @override
  String get interfaceScaleDescriptionCompact =>
      'Adjust text and interface size.';

  @override
  String get showWeatherDescriptionCompact =>
      'Show local weather on Home; tap for the forecast.';

  @override
  String get personalizationDescriptionCompact =>
      'Customize colors, AMOLED black mode and backgrounds.';

  @override
  String get wearSyncDescriptionCompact =>
      'Sync favorites to your connected watch.';

  @override
  String get alwaysShowSecondsDescriptionCompact =>
      'Show seconds when available; arrivals are estimates.';

  @override
  String get hapticFeedbackDescriptionCompact =>
      'Brief vibrations for supported actions.';

  @override
  String get smartRecommendationsDescriptionCompact =>
      'Suggest routes based on your habits and usual times.';

  @override
  String get autoFavoriteDescriptionCompact =>
      'Automatically add frequent stops to Frequent favorites.';

  @override
  String get smartNotificationDescriptionCompact =>
      'Arrival alerts at usual times; needs notifications and background location.';

  @override
  String get keepScreenAwakeDescriptionCompact =>
      'Keep the screen on while viewing a route.';

  @override
  String get backgroundTripDescriptionCompact =>
      'Trip alerts while locked; needs notifications and location.';

  @override
  String get backgroundTripIosDescriptionCompact =>
      'Trip status while locked; needs notifications and background location.';

  @override
  String get favoriteWidgetRefreshHelperCompact =>
      'Refresh at least 15 minutes apart; the system may delay it.';

  @override
  String get updateChannelDeveloperDescriptionCompact =>
      'Self-built version; update checks are disabled.';

  @override
  String get updateChannelNightlyDescriptionCompact =>
      'Get new features earlier; may be less stable.';

  @override
  String get updateChannelReleaseDescriptionCompact =>
      'Receive published release updates only.';

  @override
  String get updateCheckOffDescriptionCompact =>
      'Skip startup checks; check manually instead.';

  @override
  String get updateCheckNotifyDescriptionCompact =>
      'Check at startup and notify about updates.';

  @override
  String get updateCheckPopupDescriptionCompact =>
      'Check at startup and open the update dialog if available.';

  @override
  String get personalizationBackgroundImageDescriptionCompact =>
      'Set page backgrounds; Home applies to all transit home tabs.';

  @override
  String get personalizationColorSourceDescriptionCompact =>
      'Auto uses background colors; System uses device colors.';

  @override
  String get personalizationGlobalHomeDescriptionCompact =>
      'Apply to all transit home tabs.';

  @override
  String get personalizationAmoledDescriptionCompact =>
      'Use a black background in dark mode.';

  @override
  String get personalizationHomeGradientDescriptionCompact =>
      'Adjust the Home gradient opacity.';

  @override
  String get personalizationPerPageDescriptionCompact =>
      'Set a background for each page.';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get appearanceSectionTitle => 'Appearance';

  @override
  String get languageLabel => 'Language';

  @override
  String get languageDescription =>
      'Choose the language used throughout YABus. Follow system uses your device language. Changes apply immediately without restarting the app.';

  @override
  String get themeModeDescription =>
      'Use a light or dark interface, or follow your device theme automatically. To change accent colors, AMOLED black mode or background images, open Personalization below.';

  @override
  String get mapProviderDescription =>
      'Choose the base map service used to display stops and bus maps. This changes the map presentation, not the source of routes, stops or live arrival data.';

  @override
  String get wearSyncCategoryDescription =>
      'Choose a favorites group to send to your watch, or sync all groups. Organize stops in Favorites on your phone first; synced content is available when the watch is connected.';

  @override
  String get normalUpdateIntervalDescription =>
      'Set how often route pages request live arrivals, from 5 to 60 seconds. Shorter intervals update more frequently but use more network requests and battery. Arrival estimates still depend on the data source.';

  @override
  String get retryIntervalDescription =>
      'Set a reference delay for failed arrival requests, from 1 to 15 seconds. Actual retries wait at least as long as the normal update interval, slow down after repeated failures and honor server-requested delays. Successful requests restore the normal interval.';

  @override
  String get appUpdateManualCheckDescription =>
      'Check the selected update channel now and display the result. If an update is available, review its changes before deciding whether to download and install it.';

  @override
  String get searchHistoryLimitDescription =>
      'Keep recently opened routes so you can return to them from Search. Store up to 30 entries; setting this to 0 clears the list and stops retaining search history. Smart recommendation learning records are managed separately.';

  @override
  String get clearSearchHistoryDescription =>
      'Clear the recent routes list in Search. Favorites and smart recommendation learning records are kept. New route visits build the list again according to your history limit.';

  @override
  String get clearSmartHistoryDescription =>
      'Reset route opens, route selections, favorite and stop usage, and destination choices used by smart recommendations. Suggestions will learn again from future activity. Saved favorites are kept.';

  @override
  String get clearRouteSelectionHistoryDescription =>
      'Clear route selection counts, favorite and stop usage, and destination choices. Route open counts are kept, so recommendations may still use your previous route viewing patterns.';

  @override
  String get termsOfServiceDescription =>
      'Read the service rules, the scope of arrival information and the terms that apply when using YABus.';

  @override
  String get privacyPolicyDescription =>
      'Read how location, account and usage data are handled, along with information about personal data.';

  @override
  String get restartOnboardingDescription =>
      'Run the first-time setup again to review features, location permissions and database selection. This closes Settings and returns to setup. It does not reset all your existing favorites and preferences.';

  @override
  String get languageSystem => 'Follow system';

  @override
  String get languageName => 'English';

  @override
  String get interfaceScaleLabel => 'Interface scale';

  @override
  String get interfaceScaleDescription =>
      'Adjust text and interface sizes throughout the app. Changes apply immediately. Increase the scale for easier reading or reduce it to fit more information on screen. Your device text size setting also affects the result.';

  @override
  String interfaceScaleValue(int percent) {
    return '$percent%';
  }

  @override
  String get themeModeLabel => 'Theme mode';

  @override
  String get themeModeSystem => 'Follow system';

  @override
  String get themeModeLight => 'Light';

  @override
  String get themeModeDark => 'Dark';

  @override
  String get compactModeTitle => 'Compact mode';

  @override
  String get compactModeDescription =>
      'Turn off for full descriptions. Desktop Home stays compact.';

  @override
  String get classicHomeTitle => 'Use the classic bus home screen';

  @override
  String get classicHomeDescription =>
      'On small screens, show the four shortcut cards. Turn off to see live arrivals for your favorite stops instead.';

  @override
  String get classicHomeDescriptionCompact =>
      'Show four shortcuts instead of live arrivals on small screens.';

  @override
  String get showWeatherTitle => 'Show weather';

  @override
  String get showWeatherDescription =>
      'Show temperature and weather for your current location next to the home title. Tap it to open the full forecast. Available location and network information are required. Turn it off to hide weather from the title.';

  @override
  String get mapProviderLabel => 'Map provider';

  @override
  String get personalizationTitle => 'Personalization';

  @override
  String get personalizationDescription =>
      'Customize theme colors, AMOLED black mode, background images for individual pages and background opacity to suit your reading preferences.';

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonDelete => 'Delete';

  @override
  String get commonRetry => 'Try again';

  @override
  String get commonSettings => 'Settings';

  @override
  String get commonOpenSettings => 'Open settings';

  @override
  String get commonRefresh => 'Refresh';

  @override
  String get commonBack => 'Back';

  @override
  String get commonDownload => 'Download';

  @override
  String get commonDownloading => 'Downloading...';

  @override
  String get commonDone => 'Done';

  @override
  String get commonLater => 'Maybe later';

  @override
  String get commonNotNow => 'Not now';

  @override
  String get commonUpdate => 'Update';

  @override
  String get commonView => 'View';

  @override
  String get commonReload => 'Reload';

  @override
  String get commonClear => 'Clear';

  @override
  String get commonCenter => 'Center';

  @override
  String commonPercentage(int value) {
    return '$value%';
  }

  @override
  String get errorGeneric => 'Something went wrong. Please try again later.';

  @override
  String get errorNetwork =>
      'There is a network problem. Check your connection and try again.';

  @override
  String get errorTimeout =>
      'The connection timed out. Please try again later.';

  @override
  String get errorRateLimited => 'Too many requests. Please try again later.';

  @override
  String get transitBus => 'Bus';

  @override
  String get transitMetro => 'Metro';

  @override
  String get transitThsr => 'HSR';

  @override
  String get transitTra => 'TRA';

  @override
  String get transitYouBike => 'YouBike';

  @override
  String get transitBusHomePresence => 'Bus home';

  @override
  String get homeLayoutNoticeTitle => 'A new bus home screen';

  @override
  String get homeLayoutNoticeBody =>
      'See live arrivals for your favorite stops here. Prefer the four shortcuts? Switch anytime in Settings → Appearance.';

  @override
  String get homeLayoutUseClassic => 'Switch to classic';

  @override
  String get homeLayoutKeepNew => 'Keep new layout';

  @override
  String get homeSearchTitle => 'Search routes';

  @override
  String get homeSearchDescription =>
      'Enter a bus number, route name, or intercity route to see live arrivals.';

  @override
  String get homeFavoritesTitle => 'Favorites';

  @override
  String get homeFavoritesDescription =>
      'Organize frequently used stops and groups for quick access.';

  @override
  String get homeNearbyTitle => 'Nearby stops';

  @override
  String get homeNearbyDescription =>
      'Find bus stops near your current location.';

  @override
  String get homeBusMapTitle => 'Live bus map';

  @override
  String get homeBusMapDescription =>
      'See buses across the region and open a vehicle to view its route and stops.';

  @override
  String get homeUsualTag => 'Usual';

  @override
  String homeNextBus(String route) {
    return 'Next: $route';
  }

  @override
  String get homeAutoUpdating => 'Updates automatically';

  @override
  String get homeAutoUpdateOff => 'Auto-update is off';

  @override
  String homeLastUpdated(String time) {
    return 'Last updated $time. Pull down to update.';
  }

  @override
  String get homeBusMapShortcut => 'Bus map';

  @override
  String get homeManageFavorites => 'Manage favorites';

  @override
  String get homeSaveStopsTitle => 'Keep your usual stops here';

  @override
  String get homeSaveStopsDescription =>
      'Tap a heart, and the next bus is there whenever you open YABus.';

  @override
  String get homeFindNearby => 'Find nearby stops';

  @override
  String get homeOverviewTitle => 'Overview';

  @override
  String homeSelectedRegions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count regions selected',
      one: '1 region selected',
    );
    return '$_temp0';
  }

  @override
  String get homeOpenSettings => 'Open settings';

  @override
  String get databaseDownloadsTitle => 'Databases and downloads';

  @override
  String get announcementsTitle => 'Announcements';

  @override
  String get installAppTooltip => 'Install app';

  @override
  String get installAppTitle => 'Install this app?';

  @override
  String get installAppDescription =>
      'Install YABus so you can open it like any other app.';

  @override
  String get installAppLimitation =>
      'Some features from the full app are not available.';

  @override
  String get installAppConfirm => 'Install it! \\(^o^)/';

  @override
  String get installRequestSent => 'The install request was sent.';

  @override
  String get installCancelled => 'Installation was cancelled.';

  @override
  String get installUnavailable =>
      'This device cannot show an installation prompt right now.';

  @override
  String get smartRecommendationsTitle => 'Smart recommendations';

  @override
  String get smartRecommendationsSubtitle =>
      'Routes suggested from your usage patterns';

  @override
  String get smartRecommendationsEmpty =>
      'There are no recommendations to show yet. Open your usual routes at similar times on different days so YABus can learn when you use them. You can also grant location access in Nearby stops, then return and refresh to find nearby routes.';

  @override
  String get smartRecommendationsDisabled =>
      'This feature is off. When enabled, YABus learns which routes you open at different times and suggests them on the home screen.';

  @override
  String get smartRecommendationsGoToSettings => 'Go to settings';

  @override
  String get smartRecommendationsNeedDatabase =>
      'No local database is downloaded for the current region, so usage-based route suggestions are unavailable. Download it in Databases and downloads. Nearby stops can still be found when location is available.';

  @override
  String destinationStopId(int stopId) {
    return 'Destination stop $stopId';
  }

  @override
  String directionValue(String direction) {
    return 'Direction: $direction';
  }

  @override
  String destinationValue(String destination) {
    return 'Destination: $destination';
  }

  @override
  String approximateDistance(String distance) {
    return 'About $distance away';
  }

  @override
  String get tryAgainLater => 'Please try again later.';

  @override
  String get nearbyMapTitle => 'Nearby map';

  @override
  String get nearbyMapSubtitle => 'Where are you taking the bus today?';

  @override
  String get refreshNearbyStops => 'Refresh nearby stops';

  @override
  String get nearbyNoStopsToDisplay =>
      'There are no nearby stops to display right now.';

  @override
  String get mapNoLocations => 'There are no stop locations to display.';

  @override
  String get mapCompassResetNorth => 'Turn map to north';

  @override
  String get locationServicesDisabled => 'Location services are turned off.';

  @override
  String get locationPermissionDenied => 'Location permission was not granted.';

  @override
  String get searchTitle => 'Search routes or stops';

  @override
  String get searchHint => 'Search by bus route or stop name';

  @override
  String get searchPartialResults =>
      'Some searches could not be completed. Available results are shown.';

  @override
  String get searchClearTooltip => 'Clear search';

  @override
  String get searchShowKeypadTooltip => 'Open route keypad';

  @override
  String get searchErrorTitle => 'Search hit a snag';

  @override
  String get searchResolvingTitle => 'Looking up stops';

  @override
  String get searchResolvingMessage =>
      'Finding routes that serve matching stops...';

  @override
  String get searchEmptyTitle => 'No matching bus found';

  @override
  String get searchEmptyMessage =>
      'Try a shorter query or search by stop name.';

  @override
  String get searchEmptyNeedsDatabase =>
      'Some stop searches need a local database. Update the database and try again.';

  @override
  String get searchHistoryEmpty => 'No search history yet.';

  @override
  String get searchRecentTitle => 'Recent searches';

  @override
  String searchNearestStop(String stopName, String distance) {
    return 'Nearest to you: $stopName ($distance)';
  }

  @override
  String get searchKeypadTitle => 'Route prefixes and numbers';

  @override
  String get searchKeypadCollapseTooltip => 'Collapse route keypad';

  @override
  String get searchKeypadTextTooltip => 'Switch to text keyboard';

  @override
  String get searchKeypadBackspaceTooltip => 'Backspace';

  @override
  String get searchKeypadOther => 'Other';

  @override
  String get nearbyTitle => 'Nearby stops';

  @override
  String get nearbyLocationSettings => 'Location settings';

  @override
  String get nearbyPermissionSettings => 'Permission settings';

  @override
  String get nearbyEmpty => 'No nearby stops were found.';

  @override
  String get favoritesTitle => 'Favorites';

  @override
  String get favoritesUpdating => 'Updating';

  @override
  String get favoritesRealtimeUpdateFailed =>
      'Live information could not be updated';

  @override
  String get favoritesNoRealtime =>
      'No live information is available right now';

  @override
  String get favoritesPartialUpdateFailed =>
      'Some live information could not be updated';

  @override
  String get favoritesLoadFailed => 'Could not load favorites';

  @override
  String get favoritesUpdateFailedKeepingData =>
      'Update failed; showing the previous data';

  @override
  String favoriteRemoved(String item, String group) {
    return 'Removed $item from $group';
  }

  @override
  String get favoriteTypeRoute => 'Route';

  @override
  String get favoriteTypeStation => 'Station';

  @override
  String get favoriteTypeBoarding => 'Stop';

  @override
  String get favoriteGroupKindMixed => 'Mixed';

  @override
  String get favoriteNoUpcomingArrivals => 'No upcoming arrivals';

  @override
  String favoriteStationSide(String side) {
    return 'Side $side';
  }

  @override
  String routeIdFallback(int routeId) {
    return 'Route $routeId';
  }

  @override
  String stopIdFallback(int stopId) {
    return 'Stop $stopId';
  }

  @override
  String get favoriteFetchingRealtime => 'Getting live information';

  @override
  String get favoriteNoSelectableStops =>
      'This route has no stops to select right now.';

  @override
  String stopSequence(int number) {
    return 'Stop $number';
  }

  @override
  String favoriteDestinationSet(String stopName) {
    return 'Destination set to $stopName';
  }

  @override
  String get favoriteDestinationCleared =>
      'The destination was cleared for this favorite.';

  @override
  String get favoritesFinishSorting => 'Finish sorting';

  @override
  String get favoritesAdjustSorting => 'Reorder favorites';

  @override
  String get favoritesManageGroupsTooltip => 'Manage favorite groups';

  @override
  String favoritesUpdateCountdown(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Updates in $seconds seconds',
      one: 'Updates in 1 second',
    );
    return '$_temp0';
  }

  @override
  String get favoritesErrorTitle => 'Favorites got stuck';

  @override
  String get favoritesTryAgain => 'Try again';

  @override
  String get favoritesGroupEmpty => 'This group has no favorites.';

  @override
  String routeKeyFallback(int routeKey) {
    return 'routeKey $routeKey';
  }

  @override
  String get favoriteDestinationSettings => 'Destination settings';

  @override
  String get favoriteSetDestination => 'Set destination';

  @override
  String get favoriteClearDestination => 'Clear destination';

  @override
  String get favoritesEmptyMessage => 'You have not saved any stops yet :(';

  @override
  String get favoritesEmptyTitle => 'No regular stop yet';

  @override
  String get favoriteGroupsTitle => 'Favorite groups';

  @override
  String get favoriteGroupAddTitle => 'New group';

  @override
  String get favoriteGroupNameLabel => 'Group name';

  @override
  String get favoriteGroupNameHint => 'For example: Home';

  @override
  String get favoriteGroupCategoryLabel => 'Favorite type';

  @override
  String get favoriteGroupAddAction => 'Add';

  @override
  String get favoriteGroupDuplicate =>
      'A favorite group with this name already exists.';

  @override
  String get favoriteGroupsEmpty => 'No groups yet.';

  @override
  String get favoriteGroupDeleteTitle => 'Delete group';

  @override
  String favoriteGroupDeletePrompt(String group) {
    return 'Delete “$group”?';
  }

  @override
  String favoriteGroupSummary(String kind, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count favorites',
      one: '1 favorite',
      zero: 'No favorites',
    );
    return '$kind · $_temp0';
  }

  @override
  String get accountTitle => 'Account';

  @override
  String get accountSignedOut => 'Not signed in.';

  @override
  String accountSignedInAs(String name) {
    return 'Signed in as $name';
  }

  @override
  String wearConnectedWatch(String names) {
    return 'Connected watch: $names';
  }

  @override
  String wearConnectedWatches(String names, int count) {
    return 'Connected watches: $names ($count total)';
  }

  @override
  String get wearSyncTitle => 'Enable Wear OS sync';

  @override
  String get wearSyncDescription =>
      'Sync favorite stops from selected groups to connected Wear OS watches for quick access. Choose a group below after enabling sync. Your phone and watch need to be able to connect.';

  @override
  String get wearNoFavorites =>
      'There are no favorite stops yet. Add a favorite before syncing.';

  @override
  String get wearSyncCategory => 'Sync group';

  @override
  String get wearAllCategories => 'All groups';

  @override
  String databaseCurrentRegion(String region) {
    return 'Current region: $region';
  }

  @override
  String databaseStartupUpdate(String mode) {
    return 'On launch: $mode';
  }

  @override
  String databasePendingRegions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count regions have updates',
      one: '1 region has an update',
    );
    return '$_temp0';
  }

  @override
  String get databaseOpenPage => 'Open database page';

  @override
  String get usageAndUpdatesTitle => 'Usage and updates';

  @override
  String get alwaysShowSecondsTitle => 'Always show seconds';

  @override
  String get alwaysShowSecondsDescription =>
      'Show a more detailed countdown when arrival data includes seconds. These are estimates affected by traffic, vehicle positions and data refresh frequency, not a guarantee that the bus arrives when the countdown ends.';

  @override
  String get hapticFeedbackTitle => 'Haptic feedback';

  @override
  String get hapticFeedbackDescription =>
      'Provide a short vibration for supported taps and interactions to confirm input. Turn it off to disable this feedback. The effect also depends on your device and system settings.';

  @override
  String get showAdsTitle => 'Show ads';

  @override
  String get adsLockedMessage => ' Keep trying, haha';

  @override
  String get adsEnabledDescription => 'Take away the developer\'s lunch money.';

  @override
  String get adDensityTitle => 'Ad density';

  @override
  String get adDensityThanksOne => 'Thanks for the support!';

  @override
  String get adDensityThanksTwo => 'Wow, thanks for the love <3';

  @override
  String get adDensityThanksThree => 'Thank you, thank you, thank you!';

  @override
  String get adDensityThanksFour =>
      'You really like ads, huh? Thanks for watching!';

  @override
  String get adsPleaOne => 'Please don\'t';

  @override
  String get adsPleaTwo => 'Would begging help?';

  @override
  String get adsPleaThree => 'You can\'t do this to me';

  @override
  String get adsPleaFour => 'QAQ';

  @override
  String get adsDisableTitle => 'Are you sure?';

  @override
  String get adsDisableDescription => 'I have no money :(';

  @override
  String get adsKeepEnabled => 'Keep them on';

  @override
  String get adsDisableConfirm => 'Turn off';

  @override
  String get smartRecommendationsDescription =>
      'Suggest routes on the home screen from when you usually look them up on weekdays and weekends, showing the stop you usually use first. With insufficient history, nearby stops are used when location is available. Usage-based suggestions require a local database for your region. Turning this off hides the card; learning records can be cleared in History and privacy.';

  @override
  String get autoFavoriteTitle => 'Auto-add frequent favorites';

  @override
  String get autoFavoriteDescription =>
      'Automatically add a stop to the Frequent favorites group after you select it for boarding several times in a short period. You can organize or remove these stops in Favorites. Turning this off stops new automatic additions and keeps existing favorites.';

  @override
  String get smartNotificationTitle => 'Smart recommendation notifications';

  @override
  String get smartNotificationDescription =>
      'Around the time you usually check a route, look up arrivals at your usual stop in the background and remind you when there is a bus you can still catch. Reminders start once you have checked the same route at a similar time on several different days, and pause when you have not opened that route for two weeks (opening it from a reminder counts) until you check it again; the last reminders before a pause say so. Notification permission is required. Background location is optional: when granted, the stop follows where you are, and no reminder is sent when you are far from the route. Battery restrictions may delay checks, and a reminder is not sent every time.';

  @override
  String get smartNotificationPermissionRequired =>
      'Notification permission is required for smart recommendation notifications.';

  @override
  String get keepScreenAwakeTitle => 'Keep screen on for bus routes';

  @override
  String get keepScreenAwakeDescription =>
      'Prevent the screen from turning off due to inactivity while viewing route details, so you can watch the countdown while waiting. Normal screen behavior resumes when you leave the page. Keeping the screen on uses more battery.';

  @override
  String get backgroundTripTitle => 'Background trip alerts';

  @override
  String get pushAnnouncements => 'Announcement notifications';

  @override
  String get pushLocalOnly =>
      'Only on this device. Remote notifications do not control local boarding or arrival alerts.';

  @override
  String get pushAccount => 'Account notifications';

  @override
  String get pushAccountDetail =>
      'When signed in, receive arrival reminders and trip requests from linked services such as Discord. Turn on background trip alerts for requests. Tracking never starts silently.';

  @override
  String get pushAccountWeb =>
      'Receive arrival reminders for your signed-in account. Start trip tracking on Android or iOS.';

  @override
  String get pushRegistered => 'Registered for remote notifications';

  @override
  String get pushNotRegistered => 'Set up notifications on this device';

  @override
  String get pushDisabled => 'Remote notifications are off';

  @override
  String get pushDenied =>
      'Notifications are blocked. Allow them in your device or browser settings, then try again.';

  @override
  String get pushSystemSettings => 'Open system settings';

  @override
  String get pushRetrying => 'Changes have not synced. Reconnect and retry.';

  @override
  String get pushWaitingForApple =>
      'Waiting for Apple to register this device…';

  @override
  String get pushUnavailable =>
      'Remote notifications are unavailable. Local alerts are separate.';

  @override
  String get pushReviewTrip => 'Review trip';

  @override
  String get pushBoarded => 'I’m on board';

  @override
  String get pushNotBoarded => 'Not on board yet';

  @override
  String get pushDiscordDevices => 'Discord Bot and devices';

  @override
  String get pushLinkGuide =>
      'Use /yabus link in Discord and approve the same Discord identity on the YABus account page. Use /track to choose a phone or /remind add to notify all eligible devices. Manage this device under Usage and updates.';

  @override
  String get pushNotLinked => 'Discord Bot is not linked';

  @override
  String get pushLinked => 'Discord Bot linked';

  @override
  String get pushThisDevice => 'This device';

  @override
  String get pushArrival => 'Arrival reminders';

  @override
  String get pushTrip => 'Trip requests';

  @override
  String get pushForegroundOnly => 'Trip requests when opening YABus only';

  @override
  String get pushNoDeviceAlerts => 'No account notifications';

  @override
  String get pushManageError =>
      'Could not update the account. Check your connection and try again.';

  @override
  String get pushUnlink => 'Unlink Discord Bot';

  @override
  String get pushUnlinkConfirm =>
      'This cancels pending Discord trip requests and stops Discord messages. It does not stop an active trip, app reminders or Discord sign-in.';

  @override
  String get foregroundTripPromptsTitle =>
      'Ask about remote trips when opening YABus';

  @override
  String get foregroundTripPromptsDescription =>
      'With background trip alerts on, show requests from linked services such as Discord on this device. You confirm each trip.';

  @override
  String get backgroundTripDescription =>
      'Keep receiving trip status reminders during tracking when you switch apps or lock the screen. Notification and location permissions are required, and battery settings may limit background execution. Turning this off stops current background tracking.';

  @override
  String get backgroundTripIosDescription =>
      'Keep displaying trip status during tracking when you switch apps or lock the screen. Notification and background location permissions are required; iOS controls background update timing. Turning this off ends the current background trip status.';

  @override
  String get favoriteWidgetRefreshLabel => 'Favorite widget background refresh';

  @override
  String get favoriteWidgetRefreshHelper =>
      'Set how often Android home screen favorites widgets refresh in the background, with a minimum of 15 minutes. Battery management may delay updates. Off disables scheduled refreshes without removing widgets or saved stops.';

  @override
  String minutesValue(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes minutes',
      one: '1 minute',
    );
    return '$_temp0';
  }

  @override
  String normalUpdateInterval(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds seconds',
      one: '1 second',
    );
    return 'Normal refresh interval: $_temp0';
  }

  @override
  String retryInterval(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds seconds',
      one: '1 second',
    );
    return 'Retry interval after errors: $_temp0';
  }

  @override
  String secondsValue(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds seconds',
      one: '1 second',
    );
    return '$_temp0';
  }

  @override
  String get appUpdatesTitle => 'App updates';

  @override
  String get updateChannelLabel => 'Update channel';

  @override
  String get updateCheckOnLaunchLabel => 'Check on launch';

  @override
  String get updateChannelDeveloper => 'Developer';

  @override
  String get updateChannelNightly => 'Nightly';

  @override
  String get updateChannelRelease => 'Release';

  @override
  String get updateChannelDeveloperDescription =>
      'For development or self-built versions; app updates are not checked. Choose Nightly or Release to receive public update information.';

  @override
  String get updateChannelNightlyDescription =>
      'Compare against the latest successful build to get new features and fixes earlier. Nightly updates are more frequent and may include features still being refined.';

  @override
  String get updateChannelReleaseDescription =>
      'Compare against the latest public GitHub release, suitable for everyday use. Updates are offered for new Releases rather than every Nightly build.';

  @override
  String get updateCheckOff => 'Off';

  @override
  String get updateCheckNotify => 'Notification';

  @override
  String get updateCheckPopup => 'Pop-up';

  @override
  String get updateCheckOffDescription =>
      'Do not check automatically when the app starts. Use Check for app updates below whenever you want to check manually.';

  @override
  String get updateCheckNotifyDescription =>
      'Check the selected channel after launch and notify you when an update is available. You decide whether to review and install it.';

  @override
  String get updateCheckPopupDescription =>
      'Check the selected channel after launch and open the update dialog when a new version is available, with its changes and download options.';

  @override
  String get appUpdateChecking => 'Checking...';

  @override
  String get appUpdateCheckNow => 'Check for app updates';

  @override
  String appUpdateRecentResult(String result) {
    return 'Latest result: $result';
  }

  @override
  String appUpdateAvailableResult(String version) {
    return 'Version $version is available.';
  }

  @override
  String get appUpdateUpToDateResult => 'The app is up to date.';

  @override
  String get appUpdateUnavailableResult =>
      'Update information is unavailable right now.';

  @override
  String get appUpdateNightlyDialogTitle => 'Nightly update';

  @override
  String appUpdateReleaseDialogTitle(String version) {
    return 'Release update: $version';
  }

  @override
  String appUpdateNightlySummary(String commit) {
    return 'Nightly build $commit is ready to download.';
  }

  @override
  String appUpdateCurrentVersion(String version) {
    return 'Current version: $version';
  }

  @override
  String appUpdateLatestVersion(String version) {
    return 'Latest version: $version';
  }

  @override
  String appUpdateFullChangesMarkdown(String range, String url) {
    return 'Full changes: [$range]($url)';
  }

  @override
  String appUpdateCommitMarkdown(String commit, String url) {
    return 'Commit: [`$commit`]($url)';
  }

  @override
  String get appUpdateContentsTitle => 'What\'s new';

  @override
  String get appUpdateDownloadLink => 'Download link';

  @override
  String get appUpdateCopyDownloadLink => 'Copy download link';

  @override
  String get appUpdateDownloadLinkCopied =>
      'Download link copied to the clipboard.';

  @override
  String get appUpdateDownloadAndInstall => 'Download and install';

  @override
  String get appUpdatePreparing => 'Preparing update...';

  @override
  String get appUpdateDownloading => 'Downloading update...';

  @override
  String get appUpdatePreparingInstaller => 'Preparing installer...';

  @override
  String get appUpdateLaunchingInstaller => 'Launching installer...';

  @override
  String get appUpdatePreparingDesktopInstaller =>
      'Preparing to close the app and launch the installer...';

  @override
  String get appUpdateInstallUnsupported =>
      'In-app update installation is not supported on this platform.';

  @override
  String get appUpdateInstallPermissionRequired =>
      'Allow this app to install unknown apps, then select update again.';

  @override
  String get appUpdateInstallerLaunched => 'The installer has been launched.';

  @override
  String get appUpdateDesktopInstallerScheduled =>
      'The app will close and launch the installer.';

  @override
  String appUpdateInstallFailed(String error) {
    return 'Could not download or install the update: $error';
  }

  @override
  String get historyPrivacyTitle => 'History and privacy';

  @override
  String searchHistoryLimit(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return 'Search history limit: $_temp0';
  }

  @override
  String itemsValue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return '$_temp0';
  }

  @override
  String smartRoutesCount(int count) {
    return 'Smart recommendation routes: $count';
  }

  @override
  String routeSelectionsCount(int count) {
    return 'Route selections: $count';
  }

  @override
  String get clearSearchHistory => 'Clear search history';

  @override
  String get clearSmartHistory => 'Clear smart recommendation history';

  @override
  String get clearRouteSelectionHistory => 'Clear route selection history';

  @override
  String get termsOfService => 'Terms of service';

  @override
  String get privacyPolicy => 'Privacy policy';

  @override
  String get onboardingSettingsTitle => 'Getting started';

  @override
  String get restartOnboarding => 'Run setup again';

  @override
  String get aboutTitle => 'About';

  @override
  String get contributorsTitle => 'Contributors';

  @override
  String get communityTitle => 'Join the frog community';

  @override
  String get communityDescription => 'My Discord server uwu';

  @override
  String get feedbackTitle => 'Feedback';

  @override
  String get feedbackDescription =>
      'Report a problem, request a feature, or tell us anything';

  @override
  String get discordOpenFailed => 'Could not open the Discord community link.';

  @override
  String get instagramOpenFailed => 'Could not open the Instagram page.';

  @override
  String githubOpenFailed(String name) {
    return 'Could not open $name\'s GitHub page.';
  }

  @override
  String get databaseAutoUpdateOff => 'Do not check';

  @override
  String get databaseAutoUpdatePopup => 'Check and show a pop-up';

  @override
  String get databaseAutoUpdateNotify => 'Check and notify';

  @override
  String get databaseAutoUpdateAlways => 'Always update automatically';

  @override
  String get databaseAutoUpdateWifi => 'Auto-update on Wi-Fi only';

  @override
  String get databaseAutoUpdateCellular => 'Auto-update on mobile data only';

  @override
  String get onboardingWelcome => 'Welcome to YABus';

  @override
  String get onboardingLegalPrefix => 'By continuing, you agree to our ';

  @override
  String get onboardingLegalAnd => ' and ';

  @override
  String get onboardingLegalSuffix => '.';

  @override
  String get onboardingStart => 'Get started';

  @override
  String get onboardingContinue => 'Continue';

  @override
  String get onboardingTagline =>
      'See when your next bus comes. Just open the app.';

  @override
  String onboardingProgress(int step, int total) {
    return 'Step $step of $total';
  }

  @override
  String get onboardingStopWelcome => 'Welcome';

  @override
  String get onboardingStopCity => 'Your city';

  @override
  String get onboardingStopFavorite => 'Your stop';

  @override
  String get onboardingCityTitle => 'Where do you take the bus?';

  @override
  String get onboardingCityDescription =>
      'Your location picks the city and finds the stops around you.';

  @override
  String get onboardingCityWithoutLocation =>
      'It works without your location too. Just choose your city.';

  @override
  String get onboardingLocationUse =>
      'Your location finds nearby stops and the local weather. Until the offline data is downloaded, it is sent to the YABus server for this.';

  @override
  String get onboardingLocating => 'Finding your location…';

  @override
  String onboardingContinueIn(String city) {
    return 'Continue in $city';
  }

  @override
  String get onboardingChooseCity => 'Choose the city myself';

  @override
  String get onboardingCitySheetTitle => 'Choose your cities';

  @override
  String get onboardingCitySheetDescription =>
      'You can pick more than one, and change them later in Settings.';

  @override
  String get onboardingStopTitle => 'Which stop do you use?';

  @override
  String get onboardingStopDescription =>
      'Tap a heart to save it. It will be there whenever you open the app.';

  @override
  String get onboardingStopWithoutLocation =>
      'Search for a route you use and add its stop to your favorites. It will be there whenever you open the app.';

  @override
  String get onboardingSignIn =>
      'Have an account? Sign in to restore your favorites';

  @override
  String get onboardingLookAround => 'Look around first';

  @override
  String onboardingDownloading(int percent) {
    return 'Offline data is downloading ($percent%). You can go ahead.';
  }

  @override
  String get onboardingDownloaded => 'Offline data is ready';

  @override
  String get onboardingDownloadProblem =>
      'The offline data was not fully downloaded';

  @override
  String shellWebUpdateAvailable(String version, String buildNumber) {
    return 'A new version is available ($version+$buildNumber)';
  }

  @override
  String get shellEnableSyncTitle => 'Enable cloud sync?';

  @override
  String get shellEnableSyncDescription =>
      'After signing in, favorite stops and preferences can sync automatically. They update when you open the app and shortly after changes.';

  @override
  String get shellEnableSyncAction => 'Enable sync';

  @override
  String get shellSyncEnabled => 'Cloud sync is enabled.';

  @override
  String get shellSyncSkipped =>
      'Automatic sync was skipped. You can still sync manually later.';

  @override
  String shellSyncPreferenceFailed(String error) {
    return 'Could not save the sync preference: $error';
  }

  @override
  String get shellSignInSucceeded => 'Signed in.';

  @override
  String shellSignInFailed(String error) {
    return 'Sign-in failed: $error';
  }

  @override
  String shellAccountLinked(String provider) {
    return 'Linked the $provider account.';
  }

  @override
  String shellAccountAlreadyLinked(String provider) {
    return '$provider is already linked to this account.';
  }

  @override
  String shellLinkFailed(String error) {
    return 'Linking failed: $error';
  }

  @override
  String get shellMergeAccountsTitle => 'Merge accounts?';

  @override
  String shellMergeAccountsDescription(String provider) {
    return '$provider belongs to another account. The identities and data below will move to this account, and the source account will be deleted:';
  }

  @override
  String shellActiveDevices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'The source account has $count active devices.',
      one: 'The source account has 1 active device.',
    );
    return '$_temp0';
  }

  @override
  String get shellMergeAccountsAction => 'Merge accounts';

  @override
  String shellAccountsMerged(String provider) {
    return 'Accounts merged. $provider is now linked to this account.';
  }

  @override
  String shellMergeFailed(String error) {
    return 'Merge failed: $error';
  }

  @override
  String get shellDatabaseUpdating => 'Updating databases...';

  @override
  String shellDatabaseUpdated(String providers) {
    return 'Databases updated: $providers';
  }

  @override
  String shellDatabaseAutoUpdateFailed(String error) {
    return 'Automatic database update failed: $error';
  }

  @override
  String get shellDatabaseUpdateComplete => 'Database update complete.';

  @override
  String shellDatabaseUpdateFailed(String error) {
    return 'Database update failed: $error';
  }

  @override
  String shellDatabaseUpdatesAvailable(String providers) {
    return 'Database updates are available for: $providers';
  }

  @override
  String shellDatabaseCheckFailed(String error) {
    return 'Could not check for database updates: $error';
  }

  @override
  String get shellDatabaseUpdateDeferred => 'The database update was deferred.';

  @override
  String get etaLoading => 'Loading';

  @override
  String get etaArriving => 'Arriving';

  @override
  String get etaStale => 'Outdated';

  @override
  String etaLastUpdated(String time) {
    return 'Last updated: $time';
  }

  @override
  String etaSeconds(int seconds) {
    return '${seconds}s';
  }

  @override
  String etaMinutes(int minutes) {
    return '${minutes}m';
  }

  @override
  String etaMinutesSeconds(int minutes, int seconds) {
    return '${minutes}m\n${seconds}s';
  }

  @override
  String get autoFavoriteFallback => 'this stop';

  @override
  String autoFavoriteAdded(String label) {
    return 'Ride this often? “$label” was added to Frequent favorites.';
  }

  @override
  String get commonClose => 'Close';

  @override
  String get commonOkay => 'OK';

  @override
  String get commonEnable => 'Enable';

  @override
  String get commonUndo => 'Undo';

  @override
  String get commonAll => 'All';

  @override
  String get commonAddToHomeScreen => 'Add to Home screen';

  @override
  String get commonChooseStop => 'Choose a stop';

  @override
  String get commonAcknowledge => 'Got it';

  @override
  String get directionOutbound => 'Outbound';

  @override
  String get directionInbound => 'Inbound';

  @override
  String directionNumber(int direction) {
    return 'Direction $direction';
  }

  @override
  String directionTo(String destination) {
    return 'To $destination';
  }

  @override
  String relativeSecondsAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count seconds ago',
      one: '1 second ago',
    );
    return '$_temp0';
  }

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count minutes ago',
      one: '1 minute ago',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours ago',
      one: '1 hour ago',
    );
    return '$_temp0';
  }

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days ago',
      one: '1 day ago',
    );
    return '$_temp0';
  }

  @override
  String distanceMetersValue(int meters) {
    return '$meters m';
  }

  @override
  String distanceKilometersValue(String kilometers) {
    return '$kilometers km';
  }

  @override
  String speedKilometersPerHour(int speed) {
    return '$speed km/h';
  }

  @override
  String get busStatusNormal => 'Normal';

  @override
  String get busStatusAccident => 'Accident';

  @override
  String get busStatusBreakdown => 'Breakdown';

  @override
  String get busStatusTraffic => 'Traffic';

  @override
  String get busStatusEmergency => 'Emergency';

  @override
  String get busStatusRefueling => 'Refueling';

  @override
  String get busStatusUnclear => 'Unclear';

  @override
  String get busStatusDirectionUnclear => 'Direction unclear';

  @override
  String get busStatusOffRoute => 'Off route';

  @override
  String get busStatusNotInService => 'Not in service';

  @override
  String get busStatusFull => 'Full';

  @override
  String get busStatusChartered => 'Chartered';

  @override
  String get busStatusUnknown => 'Unknown';

  @override
  String busStatusUnknownCode(int code) {
    return 'Unknown ($code)';
  }

  @override
  String get stationFallbackTitle => 'Station';

  @override
  String get stationShortcutRequested =>
      'The station shortcut request was sent.';

  @override
  String get shortcutUnsupported =>
      'This device does not support Home screen shortcuts.';

  @override
  String get stationNotFound => 'Could not find information for this station.';

  @override
  String get stationPinTooltip => 'Add station to Home screen';

  @override
  String get stationNoSides =>
      'There are no stops to display at this station right now.';

  @override
  String stationSideLabel(String side) {
    return 'Stop $side';
  }

  @override
  String stationSideDirection(String side, String direction) {
    return '$side · $direction';
  }

  @override
  String stationSideNoRoutes(String side) {
    return 'No routes serve stop $side right now.';
  }

  @override
  String busMapTitle(String region) {
    return 'Live bus map · $region';
  }

  @override
  String busMapRouteDataLoadFailed(String error) {
    return 'Could not load route data: $error';
  }

  @override
  String get busMapRouteDetailUnavailable =>
      'Details are not available for this route right now.';

  @override
  String busMapSwitchedRegion(String region) {
    return 'Switched to $region';
  }

  @override
  String get busMapCloseFilter => 'Close filter';

  @override
  String get busMapFilterRoutes => 'Filter routes';

  @override
  String get busMapFavoritesOnly => 'Show favorite routes only';

  @override
  String get busMapLocate => 'My location';

  @override
  String get busMapSwitchRegion => 'Switch region';

  @override
  String get busMapFilterHint => 'Filter by route name or license plate';

  @override
  String get busMapNoData => 'No bus data is available right now';

  @override
  String get busMapLoadingPositions => 'Loading bus locations...';

  @override
  String busMapBusCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count buses',
      one: '1 bus',
    );
    return '$_temp0';
  }

  @override
  String busMapBusCountUpdated(int count, String updated) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count buses · $updated',
      one: '1 bus · $updated',
    );
    return '$_temp0';
  }

  @override
  String get busMapZoomForBuses =>
      'Zoom in or tap a circle to see individual buses';

  @override
  String busMapShownCount(int shown, int total) {
    return 'Showing $shown of $total buses; zoom in to see more';
  }

  @override
  String get busMapNoFavoriteRoutes =>
      'No favorite routes are available in this region';

  @override
  String get busMapNoMatches => 'No matching buses found';

  @override
  String get busMapDataStale => 'Data may be out of date';

  @override
  String get busMapDataIncomplete => 'Data may be incomplete';

  @override
  String get busMapUnsupportedTitle =>
      'The live bus map is not available in this region';

  @override
  String get busMapUnsupportedMessage =>
      'Use the menu in the upper-right corner to switch regions.';

  @override
  String get busMapRouteStops => 'Stops along the route';

  @override
  String get busMapSelectionHint =>
      'Tap a bus to see its route, direction, and stops.';

  @override
  String busMapClusterCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count buses',
      one: '1 bus',
    );
    return '$_temp0';
  }

  @override
  String busMapClusterSemantics(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count buses here. Tap to zoom in.',
      one: '1 bus here. Tap to zoom in.',
    );
    return '$_temp0';
  }

  @override
  String get busMapYourLocation => 'Your location';

  @override
  String get busMapClearSelection => 'Clear selection';

  @override
  String busMapSameRouteRunning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count buses running on this route',
      one: '1 bus running on this route',
    );
    return '$_temp0';
  }

  @override
  String busMapBareRouteCode(String code) {
    return 'This bus has route code $code, but no route name is available.';
  }

  @override
  String busMapAmbiguousFamily(String family) {
    return 'This bus belongs to the “$family” route family, but its exact service cannot be determined.';
  }

  @override
  String get busMapRouteDetails => 'Route details';

  @override
  String get busMapShowWholeRoute => 'Show full route';

  @override
  String get routeMapRefreshing => 'Updating';

  @override
  String routeMapRefreshCountdown(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Updates in $seconds seconds',
      one: 'Updates in 1 second',
    );
    return '$_temp0';
  }

  @override
  String get routeMapTitle => 'Bus map';

  @override
  String get routeMapToggleBuses => 'Buses';

  @override
  String get routeMapToggleStops => 'Stops';

  @override
  String get routeMapRecenter => 'Recenter on your location';

  @override
  String get routeMapNoData => 'No route map data is available right now';

  @override
  String get routeMapSpeed => 'Speed';

  @override
  String get routeMapBearing => 'Dir.';

  @override
  String get routeMapUpdated => 'Upd.';

  @override
  String get routeMapPosition => 'Pos.';

  @override
  String get routeMapStopSequence => 'Order';

  @override
  String get routeMapArrival => 'ETA';

  @override
  String get routeMapAngle => 'Angle';

  @override
  String get routeMapStatus => 'State';

  @override
  String get routeMapOnRoute => 'On route';

  @override
  String get routeMapSnappedToRoute => 'On line';

  @override
  String routeMapOffRoute(int meters) {
    return '$meters m off route';
  }

  @override
  String routeMapOffLine(int meters) {
    return '$meters m off line';
  }

  @override
  String get transferMissingCoordinates =>
      'This stop has no coordinates, so nearby transfers cannot be found.';

  @override
  String get transferEmpty =>
      'There are no nearby transfer options to display right now.';

  @override
  String get transferTitle => 'Nearby transfers';

  @override
  String transferWalkingRanges(String stopName) {
    return '$stopName\nBuses within a 250 m walk and YouBike stations within 300 m';
  }

  @override
  String transferRouteCount(String distance, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count routes',
      one: '1 route',
    );
    return '$distance · $_temp0';
  }

  @override
  String transferBikeAvailability(int rent, int returns) {
    return 'Rent $rent · Return $returns';
  }

  @override
  String transferBikeAvailabilityDistance(
    String distance,
    int rent,
    int returns,
  ) {
    return '$distance · Rent $rent · Return $returns';
  }

  @override
  String get routeDetailTitle => 'Bus information';

  @override
  String get routeDetailStatusRefreshing => 'Updating';

  @override
  String get routeDetailStatusLoadingRoute => 'Loading route data';

  @override
  String get routeDetailStatusLoadingRealtime => 'Loading live arrivals';

  @override
  String get routeDetailStatusRealtimeUnavailable =>
      'Live information is temporarily unavailable';

  @override
  String get routeDetailStatusLoadFailed => 'Could not load';

  @override
  String get routeDetailStatusLoadingFamily => 'Loading related services';

  @override
  String get routeDetailCancelledToday => 'Today\'s canceled departures';

  @override
  String routeDetailDirectionHeading(String direction) {
    return '$direction:';
  }

  @override
  String get routeDetailOperationsNotice => 'Service notice';

  @override
  String get routeAlertAffectedRoute => 'Affected route';

  @override
  String get routeAlertType => 'Type';

  @override
  String get routeAlertTime => 'Time';

  @override
  String get routeAlertImpact => 'Impact';

  @override
  String get routeAlertSource => 'Official source';

  @override
  String get routeAlertOpenSource => 'Open official source';

  @override
  String get routeDetailViewRoutePresence => 'Viewing route';

  @override
  String get routeDetailBackgroundPromptTitle =>
      'Enable background trip alerts?';

  @override
  String get routeDetailBackgroundPromptMessage =>
      'YABus can keep tracking this route in the background and alert you as you approach your destination.';

  @override
  String get routeDetailBackgroundNotificationPermission =>
      'Background trip alerts need notification permission to appear.';

  @override
  String get routeDetailOppoPromptTitle => 'Notice';

  @override
  String get routeDetailOppoPromptMessage =>
      'Your device may support live alerts. Enable them in YABus notification settings.';

  @override
  String get routeDetailSamsungPromptTitle => 'Samsung Now Bar settings';

  @override
  String get routeDetailSamsungPromptMessage =>
      'If trip information does not appear in Now Bar, enable Samsung\'s live notification test option.';

  @override
  String get routeDetailSamsungDeveloperSteps =>
      'If Developer options are not enabled:\nSettings → About phone → Software information → tap Build number 7 times';

  @override
  String get routeDetailSamsungLiveSteps =>
      'Then go to:\nSettings → Developer options → scroll to the bottom → More settings → Live notifications for all apps';

  @override
  String get routeDetailOpenSettingsFailed =>
      'Could not open system settings. Follow the path shown in the instructions instead.';

  @override
  String get routeDetailTripPaused => 'Background trip alerts paused';

  @override
  String get routeDetailTripResumed => 'Background trip alerts resumed';

  @override
  String get routeDetailLocationServiceRequired =>
      'Turn on location services to use background trip alerts.';

  @override
  String get routeDetailLocationPermissionRequired =>
      'Allow location access to use background trip alerts.';

  @override
  String get routeDetailNotificationPermissionRequired =>
      'Allow notifications to use arrival alerts.';

  @override
  String get routeDetailBackgroundLocationFallback =>
      'Always-on location was not enabled. Background trip alerts will continue using the last location and bus arrival data.';

  @override
  String get routeDetailBackgroundLocationTitle => 'Allow background location';

  @override
  String get routeDetailBackgroundLocationIos =>
      'To keep destination alerts and Live Activities updated in the background, set iPhone location access to Always.';

  @override
  String get routeDetailBackgroundLocationAndroid =>
      'To keep alerts working in the background, set Android location access to Allow all the time.';

  @override
  String get routeDetailAlwaysLocationTitle => 'Allow location all the time?';

  @override
  String get routeDetailAlwaysLocationMessage =>
      'YABus needs all-the-time location access to detect whether you have boarded or reached your stop in the background.';

  @override
  String get routeDetailEnableAction => 'Turn on';

  @override
  String get routeDetailDestinationPromptTitle => 'Set a destination alert?';

  @override
  String get routeDetailDestinationPromptMessage =>
      'Choose where you plan to get off and YABus will alert you as you approach.';

  @override
  String get routeDetailSetBoardingStop => 'Board here';

  @override
  String get routeDetailChangeBoardingStop => 'Change boarding';

  @override
  String get routeDetailSetDestinationAlert => 'Set destination';

  @override
  String get routeDetailBlockedDestination => 'Already set as the destination';

  @override
  String get routeDetailBlockedBoarding => 'Already set as the boarding stop';

  @override
  String get routeDetailSameBoardingDestination =>
      'The boarding stop cannot also be the destination.';

  @override
  String routeDetailBoardingStopSet(String stopName) {
    return 'Boarding stop set to $stopName.';
  }

  @override
  String routeDetailDestinationSet(String stopName) {
    return 'Destination alert set to $stopName.';
  }

  @override
  String get routeDetailManualBoardingCleared =>
      'Manual boarding stop cleared. It will be detected automatically when location becomes available.';

  @override
  String get routeDetailUsingCurrentLocation =>
      'The boarding stop will now follow your current location.';

  @override
  String get routeDetailTripActive => 'Background trip alerts active';

  @override
  String get routeDetailBusApproaching => 'Bus approaching';

  @override
  String routeDetailBusStopsAway(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Bus is $count stops away',
      one: 'Bus is 1 stop away',
    );
    return '$_temp0';
  }

  @override
  String routeDetailNearestStopValue(String stopName) {
    return 'Nearest stop: $stopName';
  }

  @override
  String get routeDetailNotBoarded => 'Not boarded';

  @override
  String routeDetailBoardingStopValue(String stopName) {
    return 'Boarding stop: $stopName';
  }

  @override
  String routeDetailDestinationValue(String stopName) {
    return 'Destination: $stopName';
  }

  @override
  String get routeDetailWaitingForLocation => 'Locating...';

  @override
  String get routeDetailLocating => 'Locating';

  @override
  String get routeDetailWaitingToBoard => 'Waiting to board';

  @override
  String get routeDetailNearestStop => 'Nearest';

  @override
  String get routeDetailDestinationNotSet => 'No destination set';

  @override
  String get routeDetailBoarded => 'Boarded';

  @override
  String get routeDetailEtaNotDeparted => 'Not departed';

  @override
  String get routeDetailEtaLastBusPassed => 'Last bus departed';

  @override
  String routeDetailEtaApproxMinutesSeconds(int minutes, int seconds) {
    return 'About ${minutes}m ${seconds}s';
  }

  @override
  String routeDetailEtaApproxMinutes(int minutes) {
    return 'About $minutes min';
  }

  @override
  String get routeDetailFavoriteStop => 'Favorite stop';

  @override
  String get routeDetailFavoriteStation => 'Favorite station';

  @override
  String get routeDetailFavoriteGroupDuplicate =>
      'A favorite group with this name already exists.';

  @override
  String routeDetailFavoriteLimit(int count) {
    return 'Favorites are limited to $count items. This item could not be added.';
  }

  @override
  String routeDetailRouteAdded(String group) {
    return 'Route added to $group';
  }

  @override
  String get routeDetailStationIdMissing =>
      'This stop cannot be matched to a station because its identifier is missing.';

  @override
  String get routeDetailStationNotSynced =>
      'Station information for this stop has not been synced yet.';

  @override
  String routeDetailStationAdded(String station, String group) {
    return '$station added to $group';
  }

  @override
  String routeDetailFavoriteAdded(String group) {
    return 'Added to $group';
  }

  @override
  String routeDetailFavoriteAddedWithDestination(
    String group,
    String destination,
  ) {
    return 'Added to $group; destination: $destination';
  }

  @override
  String get routeDetailFavoriteDestinationTitle =>
      'Set a destination for this favorite?';

  @override
  String get routeDetailFavoriteDestinationMessage =>
      'When you open it from Favorites or a widget, its destination alert will be applied automatically.';

  @override
  String get routeDetailNoSelectableStops =>
      'There are no stops to select in this direction right now.';

  @override
  String get routeDetailShortcutRequested =>
      'The Home screen shortcut request was sent.';

  @override
  String get routeDetailRouteShortcutRequested =>
      'The route shortcut request was sent.';

  @override
  String get routeDetailDestinationCleared => 'Destination alert cleared.';

  @override
  String get routeDetailGoogleMapsFailed => 'Could not open Google Maps.';

  @override
  String get routeDetailRealtimeLoading => 'Loading live data...';

  @override
  String get routeDetailNoRealtime => 'No live data';

  @override
  String get routeDetailSelectFavoriteGroup => 'Choose a favorite group';

  @override
  String get routeDetailNewGroup => 'New group';

  @override
  String get routeDetailForumFailed => 'Could not open TWBusforum.';

  @override
  String get routeDetailBackgroundDrawerTitle => 'Background trip alerts';

  @override
  String get routeDetailBackgroundDrawerMessage =>
      'Manage background tracking and destination alerts here.';

  @override
  String get routeDetailPauseBackground => 'Pause background trip alerts';

  @override
  String get routeDetailResumeBackground => 'Resume background trip alerts';

  @override
  String get routeDetailPauseBackgroundMessage =>
      'Keep your settings, but pause background tracking and alerts.';

  @override
  String get routeDetailResumeBackgroundMessage =>
      'Resume background tracking and alerts.';

  @override
  String routeDetailCurrentStop(String stopName) {
    return 'Current stop: $stopName';
  }

  @override
  String get routeDetailBoardingStopHint =>
      'If location is unavailable, you can choose a boarding stop manually.';

  @override
  String get routeDetailDestinationHint =>
      'Choose a stop for the destination alert.';

  @override
  String get routeDetailClearManualBoarding => 'Clear manual boarding stop';

  @override
  String get routeDetailReturnToCurrentLocation => 'Use current location again';

  @override
  String get routeDetailClearManualBoardingHint =>
      'Keep alerts enabled and detect the boarding stop when location becomes available.';

  @override
  String get routeDetailCurrentLocationHint =>
      'Automatically follow the nearest stop to your current location.';

  @override
  String get routeDetailClearDestinationAlert => 'Clear destination alert';

  @override
  String get routeDetailVehicleBackfill => 'Backfilled location';

  @override
  String get routeDetailVehicleRealtime => 'Live location';

  @override
  String get routeDetailVehicleSource => 'Source';

  @override
  String get routeDetailVehicleEta => 'ETA at this stop';

  @override
  String get routeDetailVehicleNotes => 'Notes';

  @override
  String get routeDetailVehicleCondition => 'Condition';

  @override
  String get routeDetailVehicleFull => 'Full';

  @override
  String get routeDetailVehicleAtStop => 'At stop';

  @override
  String get routeDetailVehicleType => 'Vehicle';

  @override
  String get routeDetailVehicleElectric => 'Electric bus';

  @override
  String get routeDetailVehicleEquipment => 'Equipment';

  @override
  String get routeDetailVehicleAccessible => 'Low-floor / accessible';

  @override
  String get routeDetailViewOnMap => 'Map';

  @override
  String get routeDetailSearchForum => 'TWBusforum';

  @override
  String get routeDetailPinBus => 'Pin bus';

  @override
  String get routeDetailUnpinBus => 'Unpin bus';

  @override
  String get routeDetailPinnedBusShort => 'Pinned';

  @override
  String get routeDetailPinnedBusStatus => 'Tracking';

  @override
  String routeDetailPinnedBusActive(int minutes) {
    return 'Pinned · auto-clears in ${minutes}m';
  }

  @override
  String routeDetailPinnedBusPinnedToast(String vehicleId) {
    return 'Pinned $vehicleId (auto-clears in 2 hours)';
  }

  @override
  String routeDetailPinnedBusUnpinnedToast(String vehicleId) {
    return 'Unpinned $vehicleId';
  }

  @override
  String routeDetailPinnedBusBannerTitle(String vehicleId) {
    return 'Pinned bus $vehicleId';
  }

  @override
  String get routeDetailPinnedBusNotOnPath =>
      'Not currently shown on this direction';

  @override
  String get routeDetailVehicleElectricShort => 'Electric';

  @override
  String get routeDetailVehicleAccessibleShort => 'Accessible';

  @override
  String get routeDetailVehicleFullShort => 'Full';

  @override
  String get routeDetailDestinationStop => 'Dest.';

  @override
  String get routeDetailNoDirectionsTitle => 'This route has no direction data';

  @override
  String get routeDetailNoDirectionsMessage =>
      'No outbound or inbound service could be found. Try again later.';

  @override
  String get routeDetailNoStopsTitle => 'This direction has no stops';

  @override
  String get routeDetailNoStopsMessage =>
      'The data may still be syncing. Refresh again shortly.';

  @override
  String get routeDetailNoMapData => 'No map data is available right now';

  @override
  String get routeDetailRouteNotice => 'Route notice';

  @override
  String get routeDetailNoticeUpdate => 'Service information has been updated';

  @override
  String get routeDetailCancelledDepartures => 'Canceled departures today';

  @override
  String routeDetailAdditionalNotices(String message, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$message ($count more)',
      one: '$message (1 more)',
    );
    return '$_temp0';
  }

  @override
  String get routeDetailErrorTitle => 'Bus information is stuck';

  @override
  String get routeDetailErrorMessage =>
      'Bus information cannot be loaded right now. Try refreshing again later.';

  @override
  String get routeDetailHideMap => 'Hide map';

  @override
  String get routeDetailShowMap => 'Show map';

  @override
  String get routeDetailJumpToNearestStop => 'Nearest stop';

  @override
  String get routeDetailScheduleTooltip => 'Route schedule';

  @override
  String get routeInfoActions => 'Route actions';

  @override
  String get routeInfoFavoriteRoute => 'Favorite route';

  @override
  String routeInfoLoadFailed(String error) {
    return 'Could not load: $error';
  }

  @override
  String get routeInfoOperators => 'Operators';

  @override
  String get routeInfoFamilySchedule => 'Related route schedule';

  @override
  String get routeInfoRelatedRoutes => 'Related routes';

  @override
  String get routeInfoShareLink => 'Share link';

  @override
  String get routeInfoLinkCopied => 'Link copied';

  @override
  String routeInfoPhone(String phone) {
    return 'Phone: $phone';
  }

  @override
  String routeInfoWebsite(String url) {
    return 'Website: $url';
  }

  @override
  String get scheduleWeekdayMon => 'Mon';

  @override
  String get scheduleWeekdayTue => 'Tue';

  @override
  String get scheduleWeekdayWed => 'Wed';

  @override
  String get scheduleWeekdayThu => 'Thu';

  @override
  String get scheduleWeekdayFri => 'Fri';

  @override
  String get scheduleWeekdaySat => 'Sat';

  @override
  String get scheduleWeekdaySun => 'Sun';

  @override
  String scheduleDateLabel(int month, int day, String weekday) {
    return '$month/$day ($weekday)';
  }

  @override
  String scheduleHolidayDateLabel(int month, int day, String weekday) {
    return '$month/$day ($weekday · holiday)';
  }

  @override
  String get scheduleChooseDate => 'Choose date';

  @override
  String get scheduleNoServiceDay => 'No departures are scheduled for this day';

  @override
  String get scheduleUnavailable => 'No schedule data is available right now';

  @override
  String get scheduleNoDepartureTimes => 'No departure times available';

  @override
  String stopScheduleSubtitle(String routeName) {
    return '$routeName · Estimated times';
  }

  @override
  String get stopScheduleDisclaimer =>
      'Estimated from the timetable; actual service may vary';

  @override
  String get stopScheduleNoTimetable => 'This route has no timetable data';

  @override
  String get stopScheduleNoStopTimes =>
      'No matching departure times are available at this stop on this day';

  @override
  String get stopScheduleFrequency => 'Service frequency';

  @override
  String get stopScheduleEstimatedArrival => 'Estimated arrival times';

  @override
  String get stopScheduleIncludesEstimates => 'Includes estimates';

  @override
  String get stopScheduleEstimateFootnote =>
      'Times marked “Includes estimates” are calculated from service frequency and travel time and are for reference only.';

  @override
  String get relatedRoutesLoadFailed =>
      'Could not load routes serving this stop';

  @override
  String relatedRoutesEmpty(String stopName) {
    return 'No routes found for “$stopName”';
  }

  @override
  String get relatedRoutesTitle => 'Routes serving this stop';

  @override
  String get stopActionSetDestination => 'Set as destination alert';

  @override
  String get stopActionSchedule => 'Departures / arrivals at this stop';

  @override
  String get stopActionRelatedRoutes => 'Routes serving this stop';

  @override
  String get stopActionTransfers => 'Nearby transfers';

  @override
  String get stopActionOpenGoogleMaps => 'Open in Google Maps';

  @override
  String get linkOpenFailed => 'Could not open the link.';

  @override
  String get announcementsSyncFailed => 'Could not sync announcements';

  @override
  String get announcementsEmpty => 'There are no announcements right now.';

  @override
  String get announcementNotFound => 'This announcement could not be found.';

  @override
  String get announcementResync => 'Sync announcements again';

  @override
  String get announcementEmbeddedContent => 'Embedded content';

  @override
  String get announcementSound => 'Notification sound';

  @override
  String get announcementReaction => 'React';

  @override
  String get announcementAddReaction => 'Add an emoji reaction';

  @override
  String get announcementFirstReaction => 'Be the first to react';

  @override
  String get announcementReactionUpdateFailed =>
      'Could not update your reaction. Please try again later.';

  @override
  String get announcementReactionSignInRequired => 'Sign in to add a reaction';

  @override
  String get legalDocumentUpdateFailed => 'Could not update the document';

  @override
  String get legalDocumentReload => 'Reload document';

  @override
  String get accountSignIn => 'Sign in';

  @override
  String get accountSignInDescription =>
      'Sign in to back up your favorite stops and settings.';

  @override
  String get accountLoginPageOpenFailed => 'Could not open the sign-in page.';

  @override
  String accountLoginFailed(String error) {
    return 'Sign-in failed: $error';
  }

  @override
  String get accountLinkPageOpenFailed =>
      'Could not open the account-linking page.';

  @override
  String accountLinkFailed(String error) {
    return 'Linking failed: $error';
  }

  @override
  String accountRefreshFailed(String error) {
    return 'Could not refresh the account: $error';
  }

  @override
  String get accountAutoSyncEnabled => 'Automatic sync is on.';

  @override
  String get accountAutoSyncDisabled => 'Automatic sync is off.';

  @override
  String accountSyncSettingsFailed(String error) {
    return 'Could not update sync settings: $error';
  }

  @override
  String get accountRouteHistoryPromptTitle => 'Sync route history?';

  @override
  String get accountRouteHistoryPromptDescription =>
      'Your recent route searches and smart recommendation activity will be uploaded to your account so they are available on your other devices. Location data is not included. You can turn this off at any time and remove history uploaded from this device.';

  @override
  String get accountEnableSync => 'Enable sync';

  @override
  String get accountRouteHistoryEnabled => 'Route history sync is on.';

  @override
  String get accountRouteHistoryDisabled => 'Route history sync is off.';

  @override
  String accountRouteHistoryUpdateFailed(String error) {
    return 'Could not update route history sync: $error';
  }

  @override
  String get accountSyncComplete => 'Sync complete.';

  @override
  String accountSyncFailed(String error) {
    return 'Sync failed: $error';
  }

  @override
  String get accountSyncConflictTitle => 'Sync conflict';

  @override
  String accountSyncConflictFallback(String namespace) {
    return 'A conflict occurred while syncing $namespace.';
  }

  @override
  String get accountSyncNamespaceFavorites => 'favorite stops and groups';

  @override
  String get accountSyncNamespacePreferences => 'preferences';

  @override
  String get accountUseCloud => 'Use cloud copy';

  @override
  String get accountTryMerge => 'Try to merge';

  @override
  String get accountOverwriteCloud => 'Overwrite cloud copy';

  @override
  String accountSyncConflictFailed(String error) {
    return 'Could not resolve the sync conflict: $error';
  }

  @override
  String get accountLoggedOut => 'Signed out.';

  @override
  String get accountLogout => 'Sign out';

  @override
  String get accountSignedIn => 'Signed in';

  @override
  String get accountDefaultDisplayName => 'Ciallo~(∠・ω< )⌒☆';

  @override
  String get accountContinueDescription =>
      'Continue with Discord or Google to create or link your account.';

  @override
  String get accountLoadedFromCurrentToken =>
      'Loaded from the current sign-in token';

  @override
  String get accountNoLinkedProviders =>
      'No linked account details have been loaded yet.';

  @override
  String accountLinkProvider(String provider) {
    return 'Link $provider';
  }

  @override
  String get accountCloudSync => 'Cloud sync';

  @override
  String get accountEnableCloudSync => 'Enable cloud sync';

  @override
  String accountLastSync(String date) {
    return 'Last synced: $date';
  }

  @override
  String get accountSyncDisabled => 'Sync is off.';

  @override
  String get accountSyncRouteHistory => 'Sync route history';

  @override
  String get accountRouteHistoryDeletionPending =>
      'Off. Removing this device\'s route history from the cloud.';

  @override
  String get accountRouteHistorySyncDescription =>
      'Recent searches and smart recommendation activity will sync. Location data is not included.';

  @override
  String get accountRouteHistoryWaitingForCloudSync =>
      'Allowed. History will upload after cloud sync is enabled.';

  @override
  String get accountRouteHistoryOptional => 'Optional and off by default.';

  @override
  String get accountSyncNow => 'Sync now';

  @override
  String accountContinueWithProvider(String provider) {
    return 'Continue with $provider';
  }

  @override
  String get accountNeverSynced => 'Never synced';

  @override
  String get feedbackSubmitted =>
      'Feedback sent. Thank you for helping us improve.';

  @override
  String get feedbackSessionExpired =>
      'Your session has expired. Sign in again before sending feedback.';

  @override
  String get feedbackSignInRequired => 'Sign in first';

  @override
  String get feedbackGoToSignIn => 'Go to sign in';

  @override
  String get feedbackSubjectLabel => 'Subject';

  @override
  String get feedbackSubjectHint => 'For example: Favorite stop sync failed';

  @override
  String get feedbackSubjectRequired => 'Enter a subject';

  @override
  String feedbackSubjectTooLong(int max) {
    return 'The subject can be at most $max characters.';
  }

  @override
  String get feedbackContentLabel => 'Details';

  @override
  String get feedbackContentHint =>
      'Describe what happened, what you expected, and how to reproduce it.';

  @override
  String get feedbackContentRequired => 'Enter some details';

  @override
  String feedbackContentTooLong(int max) {
    return 'The details can be at most $max characters.';
  }

  @override
  String get feedbackMoreInfo => 'More information (optional)';

  @override
  String get feedbackMoreInfoHint =>
      'Additional context can help us understand the issue. You can also submit without it.';

  @override
  String get feedbackCategoryLabel => 'Category (optional)';

  @override
  String get feedbackCategoryNone => 'Not specified';

  @override
  String get feedbackCategoryBug => 'Bug report';

  @override
  String get feedbackCategoryData => 'Transit data issue';

  @override
  String get feedbackCategoryFeature => 'Feature suggestion';

  @override
  String get feedbackCategoryOther => 'Other';

  @override
  String get feedbackRouteContextLabel => 'Related route / stop (optional)';

  @override
  String get feedbackRouteContextHint =>
      'For example: Taipei route 307, toward Banqiao, Taipei Main Station';

  @override
  String get feedbackContactLabel => 'Contact details (optional)';

  @override
  String get feedbackContactHint =>
      'For example: email or Discord username for follow-up questions';

  @override
  String feedbackOptionalTooLong(int max) {
    return 'Use no more than $max characters';
  }

  @override
  String get feedbackIncludeDiagnostics =>
      'Include app and display information';

  @override
  String get feedbackDiagnosticsHint =>
      'When enabled, the version, platform, language and display settings shown below will be included to help troubleshoot the issue.';

  @override
  String get feedbackDiagnosticVersion => 'App version';

  @override
  String get feedbackDiagnosticCommit => 'Code revision';

  @override
  String get feedbackDiagnosticPlatform => 'Platform';

  @override
  String get feedbackDiagnosticLocale => 'Language';

  @override
  String get feedbackDiagnosticScreen => 'Screen size (logical pixels)';

  @override
  String get feedbackDiagnosticTextScale => 'Text scale (at 14pt)';

  @override
  String get feedbackDiagnosticTheme => 'Theme';

  @override
  String get feedbackSubmitting => 'Sending...';

  @override
  String get feedbackSubmit => 'Send feedback';

  @override
  String get feedbackInvalidFormat => 'The feedback format is invalid.';

  @override
  String get feedbackSubmitFailed =>
      'Could not send feedback. Please try again later.';

  @override
  String get databaseUpToDate => 'Your databases are up to date.';

  @override
  String databaseUpdateAvailable(String provider, int version) {
    return '$provider has a new version: $version';
  }

  @override
  String databaseCheckFailed(String error) {
    return 'Could not check for database updates: $error';
  }

  @override
  String get databaseNoUpdatesAvailable => 'There are no databases to update.';

  @override
  String databaseDownloadFailed(String error) {
    return 'Could not download the database: $error';
  }

  @override
  String get databaseStartupUpdateTitle => 'Updates on launch';

  @override
  String get databaseAutoUpdateModeLabel => 'Automatic update mode';

  @override
  String get databaseAutoUpdateOffDescription =>
      'Do not automatically check for database updates on launch.';

  @override
  String get databaseAutoUpdatePopupDescription =>
      'Check on launch and show a pop-up when updates are available.';

  @override
  String get databaseAutoUpdateNotifyDescription =>
      'Check on launch and show a notification when updates are available.';

  @override
  String get databaseAutoUpdateAlwaysDescription =>
      'Download and install available updates automatically on launch.';

  @override
  String get databaseAutoUpdateWifiDescription =>
      'Update automatically on Wi-Fi. On other networks, only notify you.';

  @override
  String get databaseAutoUpdateCellularDescription =>
      'Update automatically on mobile data. On other networks, only notify you.';

  @override
  String databaseRegionVersion(String provider, int version) {
    return '$provider v$version';
  }

  @override
  String get databaseCheckNow => 'Check for updates';

  @override
  String get databaseAllUpdatesDownloaded =>
      'All available database updates were installed.';

  @override
  String get databaseDownloadUpdates => 'Install available updates';

  @override
  String get databaseRouteDatabaseTitle => 'Route database';

  @override
  String get databaseDownloaded => 'Downloaded';

  @override
  String get databaseNotDownloadedYet => 'Not downloaded yet';

  @override
  String get databaseDataSourceTitle => 'Data source';

  @override
  String get databaseDefaultRegionLabel => 'Default region';

  @override
  String get databaseSelectLocalRegions =>
      'Select the regional databases to keep on this device.';

  @override
  String get databaseSelectedRegionsDownloaded =>
      'The selected regional databases were downloaded.';

  @override
  String get databaseDownloadSelectedRegions => 'Download selected regions';

  @override
  String get databaseDiscordPresenceSection => 'Discord Rich Presence';

  @override
  String get databaseDiscordPresenceTitle => 'Enable Discord Rich Presence';

  @override
  String get databaseDiscordPresenceDescription =>
      'Share the bus you are viewing with friends (⁠ ⁠/⁠^⁠ω⁠^⁠)⁠/⁠⁠';

  @override
  String get androidDiscordPresenceDescription =>
      'Shares your activity on Discord while a background trip alert is tracking. In Settings → Usage and updates, turn on Background trip alerts, then open a bus route and start or resume tracking. Pausing tracking also pauses sharing.';

  @override
  String get databasePresenceCurrentPage => 'Current page';

  @override
  String get databasePresenceRegion => 'Region';

  @override
  String get databasePresenceRouteName => 'Route name';

  @override
  String get discordPresenceTripBoarded => 'On the bus';

  @override
  String discordPresenceTripBoardedStopsLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'On the bus, $count stops to go',
      one: 'On the bus, 1 stop to go',
      zero: 'On the bus, almost there',
    );
    return '$_temp0';
  }

  @override
  String get discordPresenceTripOvershot => 'Missed my stop, someone tell me!';

  @override
  String discordPresenceTripOvershotStops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Rode $count stops past mine, someone tell me!',
      one: 'Rode 1 stop past mine, someone tell me!',
    );
    return '$_temp0';
  }

  @override
  String databaseVersionAvailable(int version) {
    return 'Update available: v$version';
  }

  @override
  String get databaseNotDownloaded => 'Not downloaded';

  @override
  String get databaseLocalVersionNotDownloaded =>
      'Local version: not downloaded';

  @override
  String databaseLocalVersion(int version) {
    return 'Local version: $version';
  }

  @override
  String databaseRegionUpdated(String provider) {
    return 'The $provider database was updated.';
  }

  @override
  String get databaseRedownload => 'Download again';

  @override
  String databaseRegionDeleted(String provider) {
    return 'The $provider database was deleted.';
  }

  @override
  String databaseDeleteFailed(String error) {
    return 'Could not delete the database: $error';
  }

  @override
  String get regionKeelung => 'Keelung City';

  @override
  String get regionTaipei => 'Taipei City';

  @override
  String get regionNewTaipei => 'New Taipei City';

  @override
  String get regionIntercity => 'Intercity buses';

  @override
  String get regionTaoyuan => 'Taoyuan City';

  @override
  String get regionHsinchuCity => 'Hsinchu City';

  @override
  String get regionHsinchuCounty => 'Hsinchu County';

  @override
  String get regionMiaoli => 'Miaoli County';

  @override
  String get regionTaichung => 'Taichung City';

  @override
  String get regionChanghua => 'Changhua County';

  @override
  String get regionNantou => 'Nantou County';

  @override
  String get regionYunlin => 'Yunlin County';

  @override
  String get regionChiayiCity => 'Chiayi City';

  @override
  String get regionChiayiCounty => 'Chiayi County';

  @override
  String get regionTainan => 'Tainan City';

  @override
  String get regionKaohsiung => 'Kaohsiung City';

  @override
  String get regionPingtung => 'Pingtung County';

  @override
  String get regionYilan => 'Yilan County';

  @override
  String get regionHualien => 'Hualien County';

  @override
  String get regionTaitung => 'Taitung County';

  @override
  String get regionPenghu => 'Penghu County';

  @override
  String get regionKinmen => 'Kinmen County';

  @override
  String get regionLienchiang => 'Lienchiang County';

  @override
  String get personalizationColorScheme => 'Colors';

  @override
  String get personalizationDarkMode => 'Dark mode';

  @override
  String get personalizationAmoledTitle => 'Pure black (AMOLED) dark theme';

  @override
  String get personalizationAmoledDescription =>
      'Use a pure black background in dark mode to save power and improve contrast.';

  @override
  String get personalizationHomeGradient => 'Home gradient';

  @override
  String get personalizationHomeGradientDescription =>
      'Adjust the opacity of the gradient on the home screen.';

  @override
  String get personalizationGradientOpacity => 'Gradient opacity';

  @override
  String get personalizationBackgroundImage => 'Background image';

  @override
  String get personalizationBackgroundImageDescription =>
      'Set background images for individual pages. The home background also applies to the Bus, Metro, HSR, TRA, and YouBike home tabs.';

  @override
  String get personalizationChooseImage => 'Choose image';

  @override
  String get personalizationBackgroundOpacity => 'Background opacity';

  @override
  String get personalizationPerPageSettings => 'Per-page settings';

  @override
  String get personalizationPerPageDescription =>
      'Set a separate background image for each page.';

  @override
  String get personalizationOverlayOpacityTitle => 'Overlay opacity';

  @override
  String get personalizationOverlay => 'Overlay';

  @override
  String get personalizationColorSystem => 'System';

  @override
  String get personalizationColorAutomaticBackground =>
      'Automatic (background image)';

  @override
  String get personalizationColorSourceDescription =>
      'Automatic picks colors from the background image. System uses your device\'s dynamic colors.';

  @override
  String get personalizationColorAutomatic => 'Automatic';

  @override
  String get personalizationColorCustom => 'Custom';

  @override
  String get personalizationChooseColor => 'Choose a color';

  @override
  String get personalizationHue => 'Hue';

  @override
  String get personalizationSaturation => 'Saturation';

  @override
  String get personalizationBrightness => 'Brightness';

  @override
  String get personalizationPerPageBackgroundTitle => 'Page backgrounds';

  @override
  String get personalizationGlobalHomeDescription =>
      'Also applies to the Bus, Metro, HSR, TRA, and YouBike home tabs.';

  @override
  String get personalizationPageGlobalHome => 'All home tabs';

  @override
  String get personalizationPageSearch => 'Search';

  @override
  String get personalizationPageNearby => 'Nearby';

  @override
  String get personalizationPreviewAmoled => 'AMOLED black';

  @override
  String get personalizationAppearancePreview => 'Appearance preview';

  @override
  String get personalizationPreviewSearchDescription =>
      'Quickly check live arrival information';

  @override
  String get personalizationPreviewFavoritesDescription =>
      'Regular stops and groups';

  @override
  String get personalizationReplaceImage => 'Replace';

  @override
  String get personalizationRemoveImage => 'Remove';

  @override
  String get announcementDismissForever => 'Don\'t show again';

  @override
  String get announcementViewDetails => 'View announcement';

  @override
  String get databaseUpdatesDialogTitle => 'Database updates available';

  @override
  String get databaseUpdatesDialogDescription =>
      'Updates are available for these regions:';

  @override
  String databaseVersion(int version) {
    return 'Version $version';
  }

  @override
  String get databaseUpdateNow => 'Update now';

  @override
  String get accountProviderDiscord => 'Discord';

  @override
  String get accountProviderGoogle => 'Google';

  @override
  String get accountProviderApple => 'Apple';

  @override
  String get accountSignInWithApple => 'Sign in with Apple';

  @override
  String get accountDeleteTitle => 'Delete account';

  @override
  String get accountDeleteDescription =>
      'Permanently delete this account and the data stored with it in the cloud.';

  @override
  String get accountDeleteConfirmTitle => 'Delete your account?';

  @override
  String get accountDeleteConfirmMessage =>
      'Your synced favorites and preferences, feedback, announcement reactions, AI favorites access and every signed-in device will be permanently deleted. This cannot be undone.\n\nData stored on this device is kept.';

  @override
  String get accountDeleteConfirmAction => 'Delete permanently';

  @override
  String get accountDeleted => 'Your account has been deleted.';

  @override
  String accountDeleteFailed(String error) {
    return 'Could not delete the account: $error';
  }

  @override
  String get accountDeleteSignInAgain =>
      'Your sign-in has expired. Sign in again to delete the account.';

  @override
  String get accountLinkSignInAgain =>
      'Your session has expired. Sign in again to link the account.';

  @override
  String get accountGoogleSignInIncomplete =>
      'Google sign-in didn’t finish. If you didn’t cancel, try again or use another sign-in method.';

  @override
  String get accountProviderOAuth => 'OAuth';

  @override
  String get personalizationPreviewAppName => 'YABus';

  @override
  String get personalizationGifBadge => 'GIF';

  @override
  String announcementReactionCount(String emoji, int count) {
    return '$emoji $count';
  }

  @override
  String get weatherTitle => 'Weather';

  @override
  String temperatureCelsius(int temperature) {
    return '$temperature°C';
  }

  @override
  String temperatureDegrees(int temperature) {
    return '$temperature°';
  }

  @override
  String get weatherHourly => 'Hourly';

  @override
  String get weatherWeekly => '7-day forecast';

  @override
  String weatherHighLow(int high, int low) {
    return 'High $high° · Low $low°';
  }

  @override
  String get weatherFeelsLike => 'Feels like';

  @override
  String get weatherHumidity => 'Humidity';

  @override
  String get weatherWindSpeed => 'Wind';

  @override
  String get weatherPrecipitation => 'Rain';

  @override
  String get weatherNow => 'Now';

  @override
  String weatherHour(int hour) {
    return '$hour:00';
  }

  @override
  String get weatherSunrise => 'Sunrise';

  @override
  String get weatherSunset => 'Sunset';

  @override
  String weatherSourceUpdated(String time) {
    return 'Source: Central Weather Administration · Updated $time';
  }

  @override
  String get weatherLocationUnavailable =>
      'Your location is unavailable, so the weather cannot be shown. Check that location services and permission are enabled.';

  @override
  String get weatherLoadFailed =>
      'Could not load weather data. Please try again later.';

  @override
  String get weatherToday => 'Today';

  @override
  String get weatherTomorrow => 'Tomorrow';

  @override
  String weatherWeekday(String weekday) {
    return '$weekday';
  }

  @override
  String weatherCurrentSemantics(String condition, int temperature) {
    return 'Current weather: $condition, $temperature degrees';
  }

  @override
  String weatherViewTooltip(String condition) {
    return '$condition · View weather';
  }

  @override
  String get youBikeLocationUnavailable =>
      'Your location is unavailable right now. Please try again later.';

  @override
  String youBikeUsingDefaultArea(String message) {
    return '$message Showing the default area instead.';
  }

  @override
  String get youBikeNearbyStations => 'Nearby stations';

  @override
  String youBikeStationCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count stations',
      one: '1 station',
    );
    return '$_temp0';
  }

  @override
  String get youBikeNoNearbyStations => 'No stations were found nearby.';

  @override
  String get youBikeGeneralBike => 'Standard bikes';

  @override
  String get youBikeElectricBike => '2.0E e-bikes';

  @override
  String get youBikeReturnSlots => 'Open docks';

  @override
  String youBikeDistance(String distance) {
    return '$distance away';
  }

  @override
  String get youBikeStationInfo => 'Station details';

  @override
  String get youBikeSelectStationHint =>
      'Select a station in the list or a marker on the map to see available bikes, return spaces, and distance.';

  @override
  String get youBikeLocationAcquired => 'Current location found';

  @override
  String get youBikeRelocate => 'Find my location again';

  @override
  String get youBikeBackToLocation => 'Back to my location';

  @override
  String youBikeAvailability(int general, int electric, int returns) {
    return 'Standard $general · 2.0E $electric · Docks $returns';
  }

  @override
  String get metroChooseSystem => 'Choose a city, then a line.';

  @override
  String get metroMapHint =>
      'Tap a station for its next trains. Drag the map to follow the line.';

  @override
  String get metroNoLines =>
      'No lines are currently available for this metro system.';

  @override
  String get metroTimetableEstimate =>
      'Arrival times are currently estimated from the timetable.';

  @override
  String get metroFrequencyOnly =>
      'Only service frequency is currently available.';

  @override
  String metroFrequencyEstimate(int min, int max) {
    return 'Estimated from service frequency: about $min-$max minutes.';
  }

  @override
  String get metroEtaUnknown => 'The ETA source is not identified.';

  @override
  String get metroLiveArrivals => 'Live arrivals';

  @override
  String get metroStationMap => 'Station map';

  @override
  String get metroChooseLine => 'Select a metro line first.';

  @override
  String get metroNoStationSequence =>
      'No station sequence is currently available for this line.';

  @override
  String get metroNoCoordinates =>
      'No station coordinates are currently available for this metro line.';

  @override
  String metroDirectionHeading(String destination) {
    return 'Toward $destination';
  }

  @override
  String metroHeadway(int min, int max) {
    return 'Every $min-$max min';
  }

  @override
  String get metroNoLiveArrivals =>
      'No live arrivals are available for this station right now.';

  @override
  String metroFrequencyOnlyEstimate(int min, int max) {
    return 'Only a frequency estimate is available: about $min-$max minutes.';
  }

  @override
  String metroDestination(String destination) {
    return 'Toward $destination';
  }

  @override
  String get metroLocateNearest => 'Find nearest station';

  @override
  String get metroLocating => 'Finding nearest station…';

  @override
  String get metroNearbyPartial =>
      'Some metro systems could not be checked. Showing the nearest station from the available data.';

  @override
  String get metroStationLookupFailed =>
      'Could not load metro stations. Please try again.';

  @override
  String get railOperatingNotices => 'Service notices';

  @override
  String get railAllStations => 'All stations';

  @override
  String get railOtherStations => 'Other';

  @override
  String railShowDeparted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Show $count departed trains',
      one: 'Show 1 departed train',
    );
    return '$_temp0';
  }

  @override
  String railHideDeparted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Hide $count departed trains',
      one: 'Hide 1 departed train',
    );
    return '$_temp0';
  }

  @override
  String get railPickerNoMatches => 'No matching station found';

  @override
  String get railPickerNoNearby => 'No nearby station found.';

  @override
  String railPickerNearest(String station, String distance) {
    return 'Nearest station: $station (about $distance)';
  }

  @override
  String get railLocationUnavailable =>
      'Your location is unavailable right now. Please try again later.';

  @override
  String get railPickerSearchHint => 'Search by station name or code';

  @override
  String get railUseCurrentLocation => 'Use current location';

  @override
  String get railChooseStation => 'Choose station';

  @override
  String railChooseNamedStation(String station) {
    return 'Choose $station';
  }

  @override
  String get railSameStationExcluded =>
      'This station is already selected at the other end';

  @override
  String get railOrigin => 'Origin';

  @override
  String get railDestination => 'Destination';

  @override
  String get railChooseOrigin => 'Choose origin';

  @override
  String get railChooseDestination => 'Choose destination';

  @override
  String get railSwapStations => 'Swap origin and destination';

  @override
  String get railDeparted => 'Departed';

  @override
  String railDelayedMinutes(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes min late',
      one: '1 min late',
    );
    return '$_temp0';
  }

  @override
  String get railOnTime => 'On time';

  @override
  String railDepartsAt(String time) {
    return 'Departs $time';
  }

  @override
  String railMinutesUntilDeparture(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: 'In $minutes min',
      one: 'In 1 min',
    );
    return '$_temp0';
  }

  @override
  String railDurationHoursMinutes(int hours, int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '$hours hrs',
      one: '1 hr',
    );
    String _temp1 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes min',
      one: '1 min',
    );
    return '$_temp0 $_temp1';
  }

  @override
  String railDurationMinutes(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes min',
      one: '1 min',
    );
    return '$_temp0';
  }

  @override
  String railTrainSemantics(String trainNo, String trainType, String headline) {
    return 'Train $trainNo, $trainType, $headline';
  }

  @override
  String railTrainSemanticsWithStatus(
    String trainNo,
    String trainType,
    String headline,
    String status,
  ) {
    return 'Train $trainNo, $trainType, $headline, $status';
  }

  @override
  String railRouteWithTimes(
    String origin,
    String departure,
    String destination,
    String arrival,
  ) {
    return '$origin $departure → $destination $arrival';
  }

  @override
  String railStationRange(String origin, String destination) {
    return '$origin → $destination';
  }

  @override
  String get traServices => 'Trains';

  @override
  String get traStationMap => 'Station map';

  @override
  String get traSelectDifferentStations =>
      'Origin and destination must be different.';

  @override
  String get traUseLocationOrigin => 'Use my location for the origin';

  @override
  String get traSelectionPrompt =>
      'Choose an origin and destination to see trains you can still catch today.';

  @override
  String get traSearching => 'Searching...';

  @override
  String get traNoDirectServices =>
      'There are no direct trains between these stations today. A transfer may be required.';

  @override
  String traRemainingServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count trains left',
      one: '1 train left',
    );
    return '$_temp0';
  }

  @override
  String traAllServicesDeparted(String origin, String destination) {
    return 'All trains from $origin to $destination have departed today.';
  }

  @override
  String get traViewTomorrow => 'View tomorrow\'s trains';

  @override
  String get traMapHint =>
      'Tap a station to set it as the origin or destination. Tap a red train marker to view its estimated position.';

  @override
  String get traMapNoCoordinates =>
      'No TRA station coordinates are currently available.';

  @override
  String get traSetOrigin => 'Set as origin';

  @override
  String get traSetDestination => 'Set as destination';

  @override
  String traPositionArrived(String station) {
    return 'Arrived at $station';
  }

  @override
  String traPositionStopped(String station) {
    return 'Stopped at $station';
  }

  @override
  String get traTrainPositionEstimate => 'Estimated train position';

  @override
  String traEstimatedBetween(String current, String next) {
    return 'Estimated between $current and $next';
  }

  @override
  String traEstimatedArrived(String station) {
    return 'Estimated to have arrived at $station';
  }

  @override
  String traEstimatedStopped(String station) {
    return 'Estimated to be stopped at $station';
  }

  @override
  String traSegmentProgress(int percent) {
    return 'Segment progress: $percent%';
  }

  @override
  String traDataUpdated(String time) {
    return 'Data updated $time';
  }

  @override
  String get thsrObservedStation => 'Station to watch';

  @override
  String get thsrChooseStation => 'Choose station';

  @override
  String get thsrSearchServices => 'Search trains';

  @override
  String thsrServicesSummary(int upcoming, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      upcoming,
      locale: localeName,
      other: '$upcoming trains left',
      one: '1 train left',
    );
    String _temp1 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total total',
      one: '1 total',
    );
    return '$_temp0 ($_temp1)';
  }

  @override
  String get thsrQueryPrompt =>
      'Choose origin, destination, and date to view HSR trains.';

  @override
  String get thsrDayDeparted => 'All trains for this day have departed.';

  @override
  String get thsrSelectStationSeats =>
      'Choose a station to view seat availability by train.';

  @override
  String get thsrNoSeatData => 'No seat information is currently available.';

  @override
  String get thsrMapTitle => 'Station map';

  @override
  String get thsrMapNoCoordinates =>
      'No HSR station coordinates are currently available.';

  @override
  String get thsrTimetable => 'Train search';

  @override
  String get thsrSeats => 'Seat information';

  @override
  String get thsrTrainLabel => 'HSR';

  @override
  String thsrNoSeatField(String station) {
    return 'This train has no seat information for $station.';
  }

  @override
  String get thsrStandardCar => 'Standard class';

  @override
  String get thsrBusinessCar => 'Business class';

  @override
  String get thsrNotProvided => 'Not provided';

  @override
  String get thsrSeatAvailable => 'Available';

  @override
  String get thsrSeatLimited => 'Few left';

  @override
  String get thsrSeatSoldOut => 'Sold out';

  @override
  String get thsrStationNoSeats =>
      'No seat information is available for this station right now.';

  @override
  String get stopActionEtaAccuracy => 'ETA accuracy';

  @override
  String etaAccuracySubtitle(String route, String direction) {
    return '$route · $direction · ETA accuracy';
  }

  @override
  String etaAccuracyRouteSubtitle(String route) {
    return '$route · ETA accuracy';
  }

  @override
  String etaAccuracyShownBand(String band) {
    return 'When the app shows $band';
  }

  @override
  String etaAccuracyShownBandNow(String band, int minutes) {
    return 'When the app shows $band (now $minutes min)';
  }

  @override
  String etaAccuracyActual(String range) {
    return 'Buses arrived $range';
  }

  @override
  String etaAccuracyBandLabel(int min, int max) {
    return '$min–$max min';
  }

  @override
  String get etaAccuracyOnTime => 'on time';

  @override
  String etaAccuracyEarly(int minutes) {
    return '$minutes min early';
  }

  @override
  String etaAccuracyLate(int minutes) {
    return '$minutes min late';
  }

  @override
  String etaAccuracyRange(String from, String to) {
    return '$from to $to';
  }

  @override
  String get etaAccuracyColumnShown => 'Shown';

  @override
  String get etaAccuracyColumnActual => 'Arrived';

  @override
  String get etaAccuracyNotEnough => 'Not enough data';

  @override
  String get etaAccuracyLegendRange => '8 in 10 buses';

  @override
  String get etaAccuracyLegendTypical => 'Typical';

  @override
  String etaAccuracyFootnote(int days, int arrivals) {
    return 'Based on $arrivals arrivals over the past $days days. Actual arrivals may differ.';
  }

  @override
  String etaAccuracyNoticeEarly(int minutes) {
    return 'Buses this way sometimes come $minutes min earlier than shown. Leave a little early.';
  }

  @override
  String etaAccuracyNoticeLate(int minutes) {
    return 'Buses this way usually come about $minutes min later than shown.';
  }

  @override
  String get packStudio => 'UI Studio';

  @override
  String get packStudioHint =>
      'Design home, arrivals, route details and navigation. Keep your saved stops and original layout.';

  @override
  String get packOriginal => 'Original YABus';

  @override
  String get packRestore => 'Use original';

  @override
  String get packRecoverNote =>
      'The last pack could not open. The original layout is back. Your favorites and settings are intact.';

  @override
  String get packClassicHint =>
      'This choice takes effect when you return to the original layout.';

  @override
  String get packInUse => 'In use';

  @override
  String get packOnDevice => 'Installed';

  @override
  String get packShelf => 'My packs';

  @override
  String get packCatalog => 'Included collection';

  @override
  String get packCatalogHint =>
      'Explore offline. Different home screens, the same transit data.';

  @override
  String get packBundled => 'Included with YABus';

  @override
  String get packPreviouslyBundled => 'From an earlier collection';

  @override
  String get packLocal => 'Local import';

  @override
  String get packAuthor => 'Author';

  @override
  String get packDetails => 'Pack details';

  @override
  String packPages(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pages',
      one: '1 page',
    );
    return '$_temp0';
  }

  @override
  String packFavorites(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count favorites',
      one: '1 favorite',
    );
    return '$_temp0';
  }

  @override
  String get packNew => 'Create';

  @override
  String get packImport => 'Import JSON';

  @override
  String get packPreview => 'Preview';

  @override
  String get packSample => 'Preview · sample data';

  @override
  String packPreviewOnly(String label) {
    return 'Apply the pack to open $label. Services stay off in preview.';
  }

  @override
  String get packSampleEmpty => 'Toggle empty favorites';

  @override
  String get packSampleStop => 'Central Park';

  @override
  String get packSampleStopTwo => 'City Library';

  @override
  String get packInstall => 'Install only';

  @override
  String get packInstallUse => 'Install & use';

  @override
  String get packApply => 'Use this pack';

  @override
  String get packUpdate => 'Update pack';

  @override
  String get packUpdateAvailable => 'Update available';

  @override
  String get packReview => 'Review this pack';

  @override
  String get packAccessNone => 'Does not use favorites data.';

  @override
  String get packAccessCount =>
      'May display a local favorite count or adapt to saved items.';

  @override
  String get packAccessLive =>
      'YABus shows favorites and requests their live arrivals on the home screen.';

  @override
  String get packPrivacy =>
      'Packs cannot run code or send your data. Return to the original layout at any time.';

  @override
  String get packUnverified =>
      'The author is self-declared. Check the content and source before installing.';

  @override
  String get packConflict =>
      'This version or a newer one is installed. Increase the version or make a copy.';

  @override
  String get packSaved => 'Installed. Find it in My packs.';

  @override
  String get packRollBack => 'Roll back';

  @override
  String packRollbackHint(int version) {
    return 'Restore v$version and remove the current version.';
  }

  @override
  String get packRemove => 'Uninstall';

  @override
  String get packRemoveHint =>
      'All versions on this device will be removed. If in use, the original layout will return.';

  @override
  String get packDamaged => 'Unreadable pack';

  @override
  String get packCapacity =>
      'Up to 8 packs can be installed. Remove one to continue.';

  @override
  String get packStorageError =>
      'Could not save this change. Check your storage and try again.';

  @override
  String get packLoadError =>
      'Some packs could not be loaded. Other packs are still available.';

  @override
  String get packStale => 'This version has changed. Reopen the pack.';

  @override
  String get packEmpty => 'No blocks are visible right now.';

  @override
  String get packShortcuts => 'All bus tools';

  @override
  String get packShare => 'Share pack';

  @override
  String get packCopy => 'Copy JSON';

  @override
  String get packCopied => 'Copied the layout JSON without your transit data.';

  @override
  String get packShareError => 'Could not share. Try copying the JSON instead.';

  @override
  String get packReport => 'Report a problem';

  @override
  String get packEdit => 'Edit layout';

  @override
  String get packFork => 'Remix a copy';

  @override
  String get packSource => 'Edit JSON';

  @override
  String get packInput => 'Paste pack JSON here';

  @override
  String get packInputHint =>
      'Use v1 JSON up to 16 KiB. Validation and preview run locally.';

  @override
  String get packSyntax => 'Invalid JSON. Check brackets, commas and quotes.';

  @override
  String get packSchema => 'Unsupported format. Use schema 1.';

  @override
  String get packUnknownField => 'Contains an unsupported field.';

  @override
  String get packInvalid => 'Missing field, incorrect type or invalid value.';

  @override
  String get packLimit => 'Size, count or nesting limit exceeded.';

  @override
  String get packDuplicate => 'Duplicate key or destination.';

  @override
  String get packReference => 'Page or switch reference not found.';

  @override
  String get packUnreachable => 'A page cannot be reached from the first page.';

  @override
  String get packName => 'Pack name';

  @override
  String get packNewName => 'My commute';

  @override
  String get packAppearance => 'Layout style';

  @override
  String get packSpacing => 'Spacing';

  @override
  String get packCompact => 'Compact';

  @override
  String get packRegular => 'Regular';

  @override
  String get packAiry => 'Airy';

  @override
  String get packMotion => 'Fade between pages';

  @override
  String get packBlocks => 'Page blocks';

  @override
  String get packOtherScreens => 'Other screens';

  @override
  String get packAdd => 'Add a block';

  @override
  String get packUp => 'Move up';

  @override
  String get packDown => 'Move down';

  @override
  String get packActions => 'Shortcuts';

  @override
  String get packText => 'Text';

  @override
  String get packTime => 'Clock';

  @override
  String get packCount => 'Favorite count';

  @override
  String get packRegions => 'Regions';

  @override
  String get packDepartures => 'Saved departures';

  @override
  String get packPanel => 'Panel';

  @override
  String get packSwitch => 'Switch';

  @override
  String get packDivider => 'Divider';

  @override
  String get packRows => 'List';

  @override
  String get packGrid => 'Grid';

  @override
  String get packPills => 'Buttons';

  @override
  String get packBoard => 'Board';

  @override
  String get packCards => 'Cards';

  @override
  String get packLimitLabel => 'Items to show';

  @override
  String get packDefaultColor => 'Match app';

  @override
  String get packDiscard => 'Discard this edit?';

  @override
  String get packDiscardAction => 'Discard';

  @override
  String get packEditorHint =>
      'Preview before installing. For advanced changes, edit the JSON.';

  @override
  String get packSearch => 'Custom search layout';

  @override
  String get packPreviewSearch => 'Preview search results';

  @override
  String get packSearchHint =>
      'Changes the layout of bus search, not the query or the order of results.';

  @override
  String get packInputBottom => 'Keep the search box at the bottom';

  @override
  String get packBadgeStart => 'Badge on left';

  @override
  String get packBadgeEnd => 'Badge on right';

  @override
  String get packBadgeAbove => 'Badge above';

  @override
  String get packOpenFile => 'Choose a .json file';

  @override
  String get packSaveFile => 'Save .json file';

  @override
  String get packFileError =>
      'Could not read the selected file. You can paste JSON instead.';

  @override
  String get packLive => 'Toggle live preview';

  @override
  String get packLastValid => 'Last valid preview';

  @override
  String get packPriorThemes => 'Recover earlier themes';

  @override
  String get packPriorHint =>
      'Preview and convert themes on this device without replacing the originals.';

  @override
  String get packConverted =>
      'This earlier theme will be converted to an editable pack.';

  @override
  String get packCleaned =>
      'Pasted formatting was cleaned up. Sharing uses standard JSON.';

  @override
  String get packConversionNote =>
      'Converted from an earlier theme. Only supported home styles carry over. Navigation, arrival warning colors and other screens remain native.';

  @override
  String packErrorLine(int line) {
    return 'Line $line';
  }

  @override
  String packSuggestion(String name) {
    return 'Did you mean $name?';
  }

  @override
  String get packFilled => 'Filled';

  @override
  String get packRing => 'Ring';

  @override
  String get packPlain => 'Plain';

  @override
  String get packFlow => 'Pages and navigation';

  @override
  String get packAddPage => 'Add page';

  @override
  String get packPageTitle => 'Page title';

  @override
  String get packRemovePage =>
      'Remove this page and its shortcuts? You can still cancel the navigation edit.';

  @override
  String get packStack => 'Drill-down navigation';

  @override
  String get packStackHint =>
      'Off uses tabs. On adds back navigation and links any unreachable pages from the first page.';

  @override
  String get packModeOrder => 'Transit bar order';

  @override
  String get packVisibility => 'Show when';

  @override
  String get packAlways => 'Always';

  @override
  String get packIfSaved => 'Has favorites';

  @override
  String get packIfEmpty => 'No favorites';

  @override
  String get packWide => 'Wide screen';

  @override
  String get packNarrow => 'Narrow screen';

  @override
  String get packOn => 'On';

  @override
  String get packOff => 'Off';

  @override
  String get packInitiallyOn => 'Initially on';

  @override
  String get packBody => 'Body';

  @override
  String get packTitle => 'Title';

  @override
  String get packHeadline => 'Headline';

  @override
  String get packEyebrow => 'Caption';

  @override
  String get packSoft => 'Tinted';

  @override
  String get packInk => 'Accent';

  @override
  String get packReplaceColors => 'Replace custom palettes?';

  @override
  String get packReplaceColorsHint =>
      'A quick color replaces both light and dark palettes in this draft. Installed versions are unchanged.';

  @override
  String packAuthorChanged(String name) {
    return 'The previous author field was “$name”. Check the source before updating.';
  }

  @override
  String get packNewAccess => 'This version uses more favorites information';

  @override
  String get packMultiple => 'Multiple pages';

  @override
  String get packIndependent => 'No favorites data';

  @override
  String get packNoMatches => 'No packs match this filter.';

  @override
  String get packFilter => 'Filter packs';

  @override
  String get packGuide => 'Use and create packs';

  @override
  String get packGuideUse =>
      'Previews use sample data. Choose Install only to keep a pack for later. On the bus home screen, tap the up arrow to hide the pack toolbar. Tap the down arrow beside YABus to bring it back, then tap the restore icon to return to the original layout.';

  @override
  String get packHideToolbar => 'Hide home pack toolbar';

  @override
  String get packShowToolbar => 'Show home pack toolbar';

  @override
  String get packToolbarHint =>
      'Applies to all packs on this device. When hidden, tap the down arrow beside YABus to bring back the shortcuts and restore button.';

  @override
  String get packGuideSubmit =>
      'Remix, copy or share JSON in the preview menu. Submit an original file under assets/ui_packs/ in a YABus GitHub pull request. Reviewed packs ship with app releases.';

  @override
  String get packGuideAI =>
      'Copy the brief for an AI assistant, describe a layout and import the returned JSON. Only public instructions and an example are copied, not your favorites, trips or account.';

  @override
  String get packCopyBrief => 'Copy AI brief';

  @override
  String get packBriefCopied => 'Copied the brief and example.';

  @override
  String get packCopyLink => 'Copy preview link';

  @override
  String get packStation => 'Customize station boards';

  @override
  String get packStationHint =>
      'Compare all sides in one view or use tabs. Every bus keeps its original direction and stop.';

  @override
  String get packStationTabs => 'Tabs by side';

  @override
  String get packStationOverview => 'All sides';

  @override
  String get packPreviewStation => 'Preview station board';

  @override
  String get packExpress => 'Express navigation';

  @override
  String get packExpressHint =>
      'Pin the first two modes on phones. Tap the third button for all modes.';

  @override
  String get packEndRail =>
      'Move the navigation rail to the right on wide screens';

  @override
  String get packModeMenu => 'Switch transit mode';

  @override
  String get packMoreModes => 'More';

  @override
  String get packRedo => 'Redo';

  @override
  String get packPanelContents => 'Edit contents';

  @override
  String get packUnlinkConditions =>
      'This removes a switch used elsewhere. Blocks controlled by that switch will become unconditional.';

  @override
  String get packActionOrder => 'Shortcut order';

  @override
  String get packFieldOrder => 'Search field order';

  @override
  String get packFieldStop => 'Matched stop';

  @override
  String get packFieldRoute => 'Route name';

  @override
  String get packFieldDetails => 'Details';

  @override
  String get packTimed => 'Changes by time';

  @override
  String get packTimedHint =>
      'Some blocks appear only at certain local times. Try each time in the preview. This does not create alarms or background tasks.';

  @override
  String get packNow => 'Now';

  @override
  String get packTimeStart => 'Show from';

  @override
  String get packTimeEnd => 'Show until';

  @override
  String get packHours => 'During';

  @override
  String get packOutsideHours => 'Outside this time';

  @override
  String get packSetHours => 'Choose time range';

  @override
  String get packEmptyWindow => 'Choose two different times.';

  @override
  String get packSplit => 'Use two columns on wide screens';

  @override
  String get packSplitHint =>
      'Move the divider to choose the second column. Phones still show everything in order.';

  @override
  String get packSecondLane => 'Second column starts here';

  @override
  String get packRegionAccess =>
      'Shows the number of selected regions, not their names or your coordinates.';

  @override
  String get packNewShortcuts => 'New shortcuts in this version';

  @override
  String get packLocationBoundary =>
      'Nearby and map shortcuts open native screens only when tapped. The pack cannot access your location.';

  @override
  String get packLinkCopied =>
      'Link copied. It opens a preview in versions of YABus that include this release.';

  @override
  String get packReleaseMissing =>
      'This version of YABus does not include the shared release. No pack was applied.';

  @override
  String get packCopyError => 'Could not copy. Check clipboard access.';

  @override
  String get remoteTripRequestClosed =>
      'This trip request is no longer active (it was cancelled, replaced or expired).';

  @override
  String get remoteTripPromptTitle => 'Start trip tracking?';

  @override
  String remoteTripPromptBody(String route, String board, String destination) {
    return '$route: $board → $destination\nRequested from another device (for example Discord).';
  }

  @override
  String get remoteTripPromptDecline => 'Not now';

  @override
  String get remoteTripPromptStart => 'Start';

  @override
  String get remoteTripVerifyFailed =>
      'Couldn\'t confirm this trip request with the server (you may be offline or signed out), so nothing was started.';

  @override
  String get remoteTripReplaceTitle => 'Replace the trip you are tracking?';

  @override
  String remoteTripReplaceBody(String current, String requested) {
    return 'Tracking now:\n$current\n\nNew request:\n$requested\n\nOnly one trip can be tracked at a time.';
  }

  @override
  String get remoteTripReplaceKeep => 'Keep current trip';

  @override
  String get remoteTripReplaceConfirm => 'Track the new trip';

  @override
  String get remoteTripKeptCurrent =>
      'Kept the trip you are tracking and declined the request.';

  @override
  String get remoteTripNotStarted =>
      'Trip tracking didn\'t start; the request has been told.';

  @override
  String remoteTripRouteWithPath(String route, String path) {
    return '$route ($path)';
  }

  @override
  String remoteTripStops(String board, String destination) {
    return '$board → $destination';
  }

  @override
  String get remoteTripNoStop => 'not set';

  @override
  String get remoteTripOnBoard => 'On board';

  @override
  String get remoteTripAwaitingDestination =>
      'On board, stop to get off not chosen yet';

  @override
  String get packRoute => 'Route details';

  @override
  String get packRouteHint =>
      'Rearranges route controls and stops. YABus keeps live times, route directions, the map and trip alerts. Only you can start an action.';

  @override
  String get packArrival => 'Arrival row';

  @override
  String get packArrivalHint =>
      'Custom rows for saved boarding stops or station boards. Live times and destinations cannot be changed by the pack.';

  @override
  String get packPreviewRoute => 'Try route details';

  @override
  String get packRouteMenu => 'Stop actions';

  @override
  String get packArrivalOpen => 'Open arrival';

  @override
  String get packExpand => 'Show more';

  @override
  String get packCollapse => 'Show less';

  @override
  String packStopCount(int count) {
    return '$count stops';
  }

  @override
  String get packNextDirection => 'Next direction';

  @override
  String get packJumpDestination => 'Jump to destination';

  @override
  String get packVehicles => 'Buses on this route';

  @override
  String packVehicleStop(int count, String name) {
    return '$count buses at $name. Go to stop.';
  }

  @override
  String get packNoVehicles => 'No vehicle positions reported';

  @override
  String get packDirection => 'Direction';

  @override
  String get packSampleThird => 'Civic Market';

  @override
  String get packSampleFourth => 'Riverfront';

  @override
  String get packSampleFifth => 'Art Museum';

  @override
  String get packSampleSixth => 'Harbor terminal';

  @override
  String get packSampleStatus => 'Change sample journey';

  @override
  String get packSampleWaiting => 'Waiting for a bus';

  @override
  String get packSampleRiding => 'Destination selected';

  @override
  String get packSamplePaused => 'Alerts paused';

  @override
  String get packSampleLoading => 'Getting arrivals';

  @override
  String get packSampleQuiet => 'No vehicle reports';

  @override
  String packSampleBus(String name) {
    return 'Sample bus · $name';
  }

  @override
  String get packRouteTools => 'Route tools';

  @override
  String get packRouteChanges =>
      'This pack can display whether you chose a stop or paused an alert on this screen. It cannot read coordinates or change tracking in the background.';

  @override
  String get packSampleOnly => 'Sample only. Nothing was saved or started.';

  @override
  String get packWorkbench => 'Component workshop';

  @override
  String get packWorkbenchHint =>
      'Design the inside of a stop, arrival or route header. Tap a field in the sample to edit it.';

  @override
  String get packRouteHeader => 'Route header';

  @override
  String get packRouteItem => 'Stop row';

  @override
  String get packEnableItem =>
      'Arrange the name, ETA, live vehicles and actions for each stop. YABus keeps the list in route order.';

  @override
  String get packEnableHeader =>
      'Add a heading, live vehicle strip and controls above the stop list. Creating a header also enables stop rows.';

  @override
  String get packEnableStation =>
      'There is no departures block. Starting this row also enables a station board.';

  @override
  String get packStartTree => 'Start composing';

  @override
  String get packDisableTree => 'Remove customization';

  @override
  String get packDisableRoute =>
      'Remove both the route header and stop layout? Your home and arrivals will stay as they are.';

  @override
  String get packTreeTitle => 'Component tree';

  @override
  String get packEditComponent => 'Edit component';

  @override
  String get packTreeHint =>
      'Tap a row to edit. Use ⋮ to nest, move or reuse it. Time and stop name must stay visible.';

  @override
  String get packPickInPreview => 'Select directly in the sample';

  @override
  String get packTryInteractions => 'Try interactions';

  @override
  String packEditEveryUse(String name) {
    return 'Editing all uses of $name';
  }

  @override
  String get packTreeRoot => 'Back to layout';

  @override
  String get packReuse => 'Reuse a component';

  @override
  String get packExtract => 'Make reusable';

  @override
  String get packComponentId => 'Component ID';

  @override
  String get packIdentifierHint =>
      'Start with a lowercase letter. Use a–z, 0–9 and hyphens, up to 24 characters.';

  @override
  String get packDetach => 'Make a local copy';

  @override
  String get packModifyAll => 'Edit shared content';

  @override
  String get packClonePiece => 'Duplicate';

  @override
  String get packNestPiece => 'Wrap in a group';

  @override
  String get packMovePiece => 'Move into…';

  @override
  String get packAddPiece => 'Add component';

  @override
  String get packNoContainer => 'Wrap a component in a group first.';

  @override
  String get packRow => 'Row';

  @override
  String get packColumn => 'Column';

  @override
  String get packWrap => 'Flow';

  @override
  String get packDataField => 'Data field';

  @override
  String get packSymbol => 'Icon';

  @override
  String get packButton => 'Action button';

  @override
  String get packFleet => 'Vehicle strip';

  @override
  String get packStopVehicles => 'Vehicles at stop';

  @override
  String get packStopLabel => 'Stop name';

  @override
  String get packOrdinal => 'Stop number';

  @override
  String get packStopsTotal => 'Stop count';

  @override
  String get packBranch => 'Condition';

  @override
  String get packInverse => 'Show when false';

  @override
  String get packConditionDark => 'Dark mode';

  @override
  String get packConditionExpanded => 'Expanded';

  @override
  String get packConditionVehicle => 'Vehicles reported';

  @override
  String get packConditionTrip => 'Alerts available';

  @override
  String get packConditionDestination => 'At selected destination';

  @override
  String get packConditionBoarding => 'At chosen boarding stop';

  @override
  String get packConditionAlert => 'Service alert';

  @override
  String get packConditionFirst => 'First stop';

  @override
  String get packConditionLast => 'Last stop';

  @override
  String get packConditionOdd => 'Odd stop number';

  @override
  String get packSurface => 'Surface';

  @override
  String get packOutline => 'Outline';

  @override
  String get packInset => 'Padding';

  @override
  String get packRadius => 'Corner radius';

  @override
  String get packWeight => 'Flexible width in row';

  @override
  String get packAuto => 'Auto';

  @override
  String get packFold => 'Stack below this width';

  @override
  String get packAlign => 'Alignment';

  @override
  String get packStart => 'Start';

  @override
  String get packCenter => 'Center';

  @override
  String get packEnd => 'End';

  @override
  String get packSize => 'Size';

  @override
  String get packCaption => 'Caption';

  @override
  String get packInkRole => 'Foreground';

  @override
  String get packMuted => 'Subtle';

  @override
  String get packLabelButton => 'With label';

  @override
  String get packSelectTool => 'Choose up to three. Select in display order.';

  @override
  String get packTapAction => 'Tap a row';

  @override
  String get packTapOpen => 'Open directly';

  @override
  String get packTapExpand => 'Unfold actions';

  @override
  String get packTapExplain =>
      'Unfolding adds missing controls. The native menu stays available.';

  @override
  String get packDirectionsPlacement => 'Direction switcher';

  @override
  String get packAbove => 'Top';

  @override
  String get packBelow => 'Bottom';

  @override
  String get packSelector => 'Menu';

  @override
  String get packMapPlacement => 'Map on wide screens';

  @override
  String get packLeft => 'Left';

  @override
  String get packRight => 'Right';

  @override
  String get packRouteOptions => 'Layout and gestures';

  @override
  String get packProtectedFields =>
      'Keep one visible stop name and ETA. Arrival rows also require the route and direction. Move these fields instead of deleting or hiding them.';

  @override
  String get packExpandRequired =>
      'Keep a visible way to open the stop and content that changes when expanded.';

  @override
  String get packComponentLimit =>
      'This tree is too deep or large. Try fewer layers or extract a group first.';

  @override
  String get packInvalidTemplate => 'That change cannot be applied';

  @override
  String get packTapSample => 'Tap a field to edit';

  @override
  String get packAddExpansion => 'Expandable group';

  @override
  String get packBackToTree => 'Back to components';

  @override
  String get packBare => 'None';

  @override
  String get packAccent => 'Accent';

  @override
  String get packArrow => 'Arrow';

  @override
  String get packTransfer => 'Transfer';

  @override
  String get packFlag => 'Flag';

  @override
  String get packWalk => 'Walk';

  @override
  String get packRail => 'Rail';

  @override
  String get packStyle => 'Typography';

  @override
  String get packSourceField => 'Display';

  @override
  String get packToolAction => 'Action';

  @override
  String get packTreeUnlinked =>
      'This arrival row needs a source. Enable the station board to continue? You can also cancel and restore a departures block.';

  @override
  String get packKeepTree => 'Apply to draft';

  @override
  String packDirectionExample(String name) {
    return 'To $name';
  }

  @override
  String get packChoose => 'Branch on a condition';

  @override
  String get packChooseHint =>
      'Both versions start the same. Edit each side independently. Required information must stay visible in both.';

  @override
  String get packChooseYes => 'If true';

  @override
  String get packChooseNo => 'Otherwise';

  @override
  String get packKeepYes => 'Keep only the first branch';

  @override
  String get packKeepNo => 'Keep only the second branch';

  @override
  String get packBoardHere => 'Boarding stop';

  @override
  String get packExitHere => 'Destination';

  @override
  String get packVehiclesOnMap => 'Reported buses';

  @override
  String get packCaseFailed =>
      'The alternatives must each contain the same required fields, ETA and vehicle controls. Change their style or position instead.';

  @override
  String get packLayers => 'Display layers';

  @override
  String get packLayerHint =>
      'Display only, for this visit. No settings or trips change.';

  @override
  String get packNewLayer => 'New display switch';

  @override
  String get packLayerTitle => 'Display name';

  @override
  String packLayerChoice(String name) {
    return 'Switch: $name';
  }

  @override
  String get packLayerInitial => 'Show initially';

  @override
  String get packLayerRemove =>
      'Removing its last use also removes the switch.';

  @override
  String get packBoardView => 'Change how stops are shown';

  @override
  String get packReplaceComponent => 'Replace with a shared component';

  @override
  String get packTextWeight => 'Text weight';

  @override
  String get packBold => 'Bold';

  @override
  String packLayerSummary(int count) {
    return 'Display layers: $count. They only affect this visit.';
  }

  @override
  String get packSourceRequired =>
      'This field comes from YABus. Change its appearance or move it, but keep it visible.';

  @override
  String get packUsesHint =>
      'Select a surface to preview this component there. Counts include hidden branches.';

  @override
  String get packSampleChooseStop => 'Choose a sample stop';

  @override
  String get packSampleDisabled => 'Trip reminders off';

  @override
  String get packSampleAllStops => 'Show all six sample stops';
}
