import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('ar'),
    Locale('en'),
  ];

  /// Application display name
  ///
  /// In en, this message translates to:
  /// **'Field Sales CRM'**
  String get appName;

  /// No description provided for @welcomeTitle.
  ///
  /// In en, this message translates to:
  /// **'Welcome'**
  String get welcomeTitle;

  /// No description provided for @welcomeBody.
  ///
  /// In en, this message translates to:
  /// **'Your customers, visits and tasks in one place.'**
  String get welcomeBody;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @languageArabic.
  ///
  /// In en, this message translates to:
  /// **'العربية'**
  String get languageArabic;

  /// No description provided for @apiStatusTitle.
  ///
  /// In en, this message translates to:
  /// **'Server'**
  String get apiStatusTitle;

  /// No description provided for @apiChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking connection…'**
  String get apiChecking;

  /// No description provided for @apiReachable.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get apiReachable;

  /// No description provided for @apiUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Cannot reach the server'**
  String get apiUnreachable;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @buildLabel.
  ///
  /// In en, this message translates to:
  /// **'Build {mode}'**
  String buildLabel(String mode);

  /// No description provided for @signInTitle.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signInTitle;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @showPassword.
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get showPassword;

  /// No description provided for @hidePassword.
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get hidePassword;

  /// No description provided for @signInButton.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signInButton;

  /// No description provided for @emailRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter your email address'**
  String get emailRequired;

  /// No description provided for @emailInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get emailInvalid;

  /// No description provided for @passwordRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter your password'**
  String get passwordRequired;

  /// No description provided for @chooseCompany.
  ///
  /// In en, this message translates to:
  /// **'Choose your company'**
  String get chooseCompany;

  /// No description provided for @chooseCompanyHelp.
  ///
  /// In en, this message translates to:
  /// **'This email belongs to more than one company.'**
  String get chooseCompanyHelp;

  /// No description provided for @mfaTitle.
  ///
  /// In en, this message translates to:
  /// **'Verification code'**
  String get mfaTitle;

  /// No description provided for @mfaHelp.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit code from your authenticator app.'**
  String get mfaHelp;

  /// No description provided for @mfaCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'6-digit code'**
  String get mfaCodeLabel;

  /// No description provided for @mfaCodeInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit code'**
  String get mfaCodeInvalid;

  /// No description provided for @verify.
  ///
  /// In en, this message translates to:
  /// **'Verify'**
  String get verify;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @errInvalidCredentials.
  ///
  /// In en, this message translates to:
  /// **'Email or password is incorrect.'**
  String get errInvalidCredentials;

  /// No description provided for @errInvalidCode.
  ///
  /// In en, this message translates to:
  /// **'That code is wrong or has expired. Go back and sign in again.'**
  String get errInvalidCode;

  /// No description provided for @errThrottled.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Wait a minute and try again.'**
  String get errThrottled;

  /// No description provided for @errNetwork.
  ///
  /// In en, this message translates to:
  /// **'No connection. Check your internet and try again.'**
  String get errNetwork;

  /// No description provided for @errServer.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong on our side. Try again.'**
  String get errServer;

  /// No description provided for @sessionExpired.
  ///
  /// In en, this message translates to:
  /// **'Your session expired. Please sign in again.'**
  String get sessionExpired;

  /// No description provided for @signOut.
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get signOut;

  /// No description provided for @roleLabel.
  ///
  /// In en, this message translates to:
  /// **'Role: {role}'**
  String roleLabel(String role);

  /// No description provided for @offlineAccountNotice.
  ///
  /// In en, this message translates to:
  /// **'Offline: showing your last known account details.'**
  String get offlineAccountNotice;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @customersTitle.
  ///
  /// In en, this message translates to:
  /// **'Customers'**
  String get customersTitle;

  /// No description provided for @customerDetailsTitle.
  ///
  /// In en, this message translates to:
  /// **'Customer details'**
  String get customerDetailsTitle;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search name, city, email or phone'**
  String get searchHint;

  /// No description provided for @clearSearch.
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get clearSearch;

  /// No description provided for @filters.
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get filters;

  /// No description provided for @applyFilters.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get applyFilters;

  /// No description provided for @clearFilters.
  ///
  /// In en, this message translates to:
  /// **'Clear filters'**
  String get clearFilters;

  /// No description provided for @statusAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get statusAll;

  /// No description provided for @statusLead.
  ///
  /// In en, this message translates to:
  /// **'Lead'**
  String get statusLead;

  /// No description provided for @statusActive.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get statusActive;

  /// No description provided for @statusInactive.
  ///
  /// In en, this message translates to:
  /// **'Inactive'**
  String get statusInactive;

  /// No description provided for @showArchived.
  ///
  /// In en, this message translates to:
  /// **'Show archived customers'**
  String get showArchived;

  /// No description provided for @archivedBadge.
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get archivedBadge;

  /// No description provided for @category.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get category;

  /// No description provided for @city.
  ///
  /// In en, this message translates to:
  /// **'City'**
  String get city;

  /// No description provided for @tag.
  ///
  /// In en, this message translates to:
  /// **'Tag'**
  String get tag;

  /// No description provided for @noCustomersTitle.
  ///
  /// In en, this message translates to:
  /// **'No customers yet'**
  String get noCustomersTitle;

  /// No description provided for @noCustomersBody.
  ///
  /// In en, this message translates to:
  /// **'Customers assigned to you will appear here.'**
  String get noCustomersBody;

  /// No description provided for @noResultsTitle.
  ///
  /// In en, this message translates to:
  /// **'No customers match'**
  String get noResultsTitle;

  /// No description provided for @noResultsBody.
  ///
  /// In en, this message translates to:
  /// **'Try a different search or clear the filters.'**
  String get noResultsBody;

  /// No description provided for @offlineListNotice.
  ///
  /// In en, this message translates to:
  /// **'Offline: showing saved customers from {time}.'**
  String offlineListNotice(String time);

  /// No description provided for @offlineListNoticeNoTime.
  ///
  /// In en, this message translates to:
  /// **'Offline: showing saved customers.'**
  String get offlineListNoticeNoTime;

  /// No description provided for @offlineEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Nothing saved on this device matches. Connect to load customers.'**
  String get offlineEmptyBody;

  /// No description provided for @offlineDetailNotice.
  ///
  /// In en, this message translates to:
  /// **'Offline: showing saved details from {time}.'**
  String offlineDetailNotice(String time);

  /// No description provided for @loadMoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load more. Tap to retry.'**
  String get loadMoreFailed;

  /// No description provided for @errCustomersNetwork.
  ///
  /// In en, this message translates to:
  /// **'Can\'t load customers. Check your connection.'**
  String get errCustomersNetwork;

  /// No description provided for @errCustomersServer.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong loading customers.'**
  String get errCustomersServer;

  /// No description provided for @errCustomersForbidden.
  ///
  /// In en, this message translates to:
  /// **'You don\'t have permission to view customers.'**
  String get errCustomersForbidden;

  /// No description provided for @errCustomerNotFound.
  ///
  /// In en, this message translates to:
  /// **'This customer isn\'t available anymore.'**
  String get errCustomerNotFound;

  /// No description provided for @refreshFailedBanner.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t refresh. Showing what was loaded before.'**
  String get refreshFailedBanner;

  /// No description provided for @fieldPhone.
  ///
  /// In en, this message translates to:
  /// **'Phone'**
  String get fieldPhone;

  /// No description provided for @fieldWebsite.
  ///
  /// In en, this message translates to:
  /// **'Website'**
  String get fieldWebsite;

  /// No description provided for @fieldAddress.
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get fieldAddress;

  /// No description provided for @fieldCountry.
  ///
  /// In en, this message translates to:
  /// **'Country'**
  String get fieldCountry;

  /// No description provided for @fieldSource.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get fieldSource;

  /// No description provided for @fieldNotes.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get fieldNotes;

  /// No description provided for @fieldTags.
  ///
  /// In en, this message translates to:
  /// **'Tags'**
  String get fieldTags;

  /// No description provided for @fieldStatus.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get fieldStatus;

  /// No description provided for @fieldCreated.
  ///
  /// In en, this message translates to:
  /// **'Created'**
  String get fieldCreated;

  /// No description provided for @fieldUpdated.
  ///
  /// In en, this message translates to:
  /// **'Updated'**
  String get fieldUpdated;

  /// No description provided for @backToList.
  ///
  /// In en, this message translates to:
  /// **'Back to customers'**
  String get backToList;

  /// No description provided for @tasksTitle.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get tasksTitle;

  /// No description provided for @contactsTitle.
  ///
  /// In en, this message translates to:
  /// **'Contacts'**
  String get contactsTitle;

  /// No description provided for @activityTitle.
  ///
  /// In en, this message translates to:
  /// **'Activity'**
  String get activityTitle;

  /// No description provided for @logActivity.
  ///
  /// In en, this message translates to:
  /// **'Log activity'**
  String get logActivity;

  /// No description provided for @addContact.
  ///
  /// In en, this message translates to:
  /// **'Add contact'**
  String get addContact;

  /// No description provided for @editContact.
  ///
  /// In en, this message translates to:
  /// **'Edit contact'**
  String get editContact;

  /// No description provided for @addTask.
  ///
  /// In en, this message translates to:
  /// **'Add task'**
  String get addTask;

  /// No description provided for @newTask.
  ///
  /// In en, this message translates to:
  /// **'New task'**
  String get newTask;

  /// No description provided for @noContacts.
  ///
  /// In en, this message translates to:
  /// **'No contacts yet.'**
  String get noContacts;

  /// No description provided for @noActivity.
  ///
  /// In en, this message translates to:
  /// **'No activity yet. Log your first visit or call.'**
  String get noActivity;

  /// No description provided for @primaryBadge.
  ///
  /// In en, this message translates to:
  /// **'Primary'**
  String get primaryBadge;

  /// No description provided for @typeVisit.
  ///
  /// In en, this message translates to:
  /// **'Visit'**
  String get typeVisit;

  /// No description provided for @typeCall.
  ///
  /// In en, this message translates to:
  /// **'Call'**
  String get typeCall;

  /// No description provided for @typeMeeting.
  ///
  /// In en, this message translates to:
  /// **'Meeting'**
  String get typeMeeting;

  /// No description provided for @typeNote.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get typeNote;

  /// No description provided for @fieldType.
  ///
  /// In en, this message translates to:
  /// **'Type'**
  String get fieldType;

  /// No description provided for @fieldSummary.
  ///
  /// In en, this message translates to:
  /// **'What happened?'**
  String get fieldSummary;

  /// No description provided for @fieldOutcome.
  ///
  /// In en, this message translates to:
  /// **'Outcome (optional)'**
  String get fieldOutcome;

  /// No description provided for @fieldContact.
  ///
  /// In en, this message translates to:
  /// **'Contact (optional)'**
  String get fieldContact;

  /// No description provided for @noContactChoice.
  ///
  /// In en, this message translates to:
  /// **'No specific contact'**
  String get noContactChoice;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @fieldFullName.
  ///
  /// In en, this message translates to:
  /// **'Full name'**
  String get fieldFullName;

  /// No description provided for @fieldJobTitle.
  ///
  /// In en, this message translates to:
  /// **'Job title (optional)'**
  String get fieldJobTitle;

  /// No description provided for @fieldPhoneOptional.
  ///
  /// In en, this message translates to:
  /// **'Phone (optional)'**
  String get fieldPhoneOptional;

  /// No description provided for @fieldEmailOptional.
  ///
  /// In en, this message translates to:
  /// **'Email (optional)'**
  String get fieldEmailOptional;

  /// No description provided for @fieldNotesOptional.
  ///
  /// In en, this message translates to:
  /// **'Notes (optional)'**
  String get fieldNotesOptional;

  /// No description provided for @fieldPrimary.
  ///
  /// In en, this message translates to:
  /// **'Primary contact'**
  String get fieldPrimary;

  /// No description provided for @taskTitleField.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get taskTitleField;

  /// No description provided for @taskDetailsField.
  ///
  /// In en, this message translates to:
  /// **'Details (optional)'**
  String get taskDetailsField;

  /// No description provided for @dueDateField.
  ///
  /// In en, this message translates to:
  /// **'Due date (optional)'**
  String get dueDateField;

  /// No description provided for @noDueDate.
  ///
  /// In en, this message translates to:
  /// **'No due date'**
  String get noDueDate;

  /// No description provided for @clearDate.
  ///
  /// In en, this message translates to:
  /// **'Clear date'**
  String get clearDate;

  /// No description provided for @viewOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get viewOpen;

  /// No description provided for @viewOverdue.
  ///
  /// In en, this message translates to:
  /// **'Overdue'**
  String get viewOverdue;

  /// No description provided for @viewDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get viewDone;

  /// No description provided for @markDone.
  ///
  /// In en, this message translates to:
  /// **'Mark done'**
  String get markDone;

  /// No description provided for @overdueBadge.
  ///
  /// In en, this message translates to:
  /// **'Overdue'**
  String get overdueBadge;

  /// No description provided for @dueOn.
  ///
  /// In en, this message translates to:
  /// **'Due {date}'**
  String dueOn(String date);

  /// No description provided for @noTasksOpen.
  ///
  /// In en, this message translates to:
  /// **'No open tasks.'**
  String get noTasksOpen;

  /// No description provided for @noTasksOverdue.
  ///
  /// In en, this message translates to:
  /// **'Nothing is overdue.'**
  String get noTasksOverdue;

  /// No description provided for @noTasksDone.
  ///
  /// In en, this message translates to:
  /// **'No completed tasks yet.'**
  String get noTasksDone;

  /// No description provided for @errRequired.
  ///
  /// In en, this message translates to:
  /// **'This field is required'**
  String get errRequired;

  /// No description provided for @errInvalidPhone.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid phone number'**
  String get errInvalidPhone;

  /// No description provided for @errInvalidEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get errInvalidEmail;

  /// No description provided for @errTooLong.
  ///
  /// In en, this message translates to:
  /// **'Too long'**
  String get errTooLong;

  /// No description provided for @errSaveNetwork.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save. Check your connection and try again.'**
  String get errSaveNetwork;

  /// No description provided for @errSaveInvalid.
  ///
  /// In en, this message translates to:
  /// **'The server rejected some values. Check the form and try again.'**
  String get errSaveInvalid;

  /// No description provided for @errSaveForbidden.
  ///
  /// In en, this message translates to:
  /// **'You don\'t have permission to do this.'**
  String get errSaveForbidden;

  /// No description provided for @errSaveThrottled.
  ///
  /// In en, this message translates to:
  /// **'Too many requests. Wait a moment and try again.'**
  String get errSaveThrottled;

  /// No description provided for @errSaveServer.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong saving. Try again.'**
  String get errSaveServer;

  /// No description provided for @errConflict.
  ///
  /// In en, this message translates to:
  /// **'Someone else changed this. The latest version is shown; review it and save again.'**
  String get errConflict;

  /// No description provided for @errTaskChanged.
  ///
  /// In en, this message translates to:
  /// **'This task was changed elsewhere. The list was refreshed.'**
  String get errTaskChanged;

  /// No description provided for @errSectionLoad.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load. Tap to retry.'**
  String get errSectionLoad;

  /// No description provided for @activityLogged.
  ///
  /// In en, this message translates to:
  /// **'Activity logged'**
  String get activityLogged;

  /// No description provided for @taskCreated.
  ///
  /// In en, this message translates to:
  /// **'Task created'**
  String get taskCreated;

  /// No description provided for @contactSaved.
  ///
  /// In en, this message translates to:
  /// **'Contact saved'**
  String get contactSaved;

  /// No description provided for @taskCompleted.
  ///
  /// In en, this message translates to:
  /// **'Task completed'**
  String get taskCompleted;

  /// No description provided for @loadMore.
  ///
  /// In en, this message translates to:
  /// **'Load more'**
  String get loadMore;

  /// No description provided for @outboxTitle.
  ///
  /// In en, this message translates to:
  /// **'Waiting to sync'**
  String get outboxTitle;

  /// No description provided for @outboxEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing is waiting. Everything you saved has reached the server.'**
  String get outboxEmpty;

  /// No description provided for @outboxSavedOffline.
  ///
  /// In en, this message translates to:
  /// **'No connection. Saved on this device and will be sent automatically.'**
  String get outboxSavedOffline;

  /// No description provided for @outboxKindContact.
  ///
  /// In en, this message translates to:
  /// **'New contact'**
  String get outboxKindContact;

  /// No description provided for @outboxKindActivity.
  ///
  /// In en, this message translates to:
  /// **'New activity'**
  String get outboxKindActivity;

  /// No description provided for @outboxKindTask.
  ///
  /// In en, this message translates to:
  /// **'New task'**
  String get outboxKindTask;

  /// No description provided for @outboxStatusPending.
  ///
  /// In en, this message translates to:
  /// **'Waiting to send'**
  String get outboxStatusPending;

  /// No description provided for @outboxStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Needs attention'**
  String get outboxStatusFailed;

  /// No description provided for @outboxWillRetry.
  ///
  /// In en, this message translates to:
  /// **'Will retry automatically.'**
  String get outboxWillRetry;

  /// No description provided for @outboxSyncNow.
  ///
  /// In en, this message translates to:
  /// **'Send now'**
  String get outboxSyncNow;

  /// No description provided for @outboxDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get outboxDiscard;

  /// No description provided for @outboxDiscardConfirm.
  ///
  /// In en, this message translates to:
  /// **'Discard this item? It has not been sent and cannot be recovered.'**
  String get outboxDiscardConfirm;

  /// No description provided for @outboxSignOutWarning.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 item has not been sent yet and will be deleted if you sign out.} other{{count} items have not been sent yet and will be deleted if you sign out.}}'**
  String outboxSignOutWarning(int count);

  /// No description provided for @outboxSignOutAnyway.
  ///
  /// In en, this message translates to:
  /// **'Sign out and delete'**
  String get outboxSignOutAnyway;

  /// No description provided for @roleAdmin.
  ///
  /// In en, this message translates to:
  /// **'Company admin'**
  String get roleAdmin;

  /// No description provided for @roleManager.
  ///
  /// In en, this message translates to:
  /// **'Manager'**
  String get roleManager;

  /// No description provided for @roleRep.
  ///
  /// In en, this message translates to:
  /// **'Sales representative'**
  String get roleRep;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['ar', 'en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
