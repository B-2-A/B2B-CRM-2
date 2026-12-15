// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'Field Sales CRM';

  @override
  String get welcomeTitle => 'Welcome';

  @override
  String get welcomeBody => 'Your customers, visits and tasks in one place.';

  @override
  String get language => 'Language';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageArabic => 'العربية';

  @override
  String get apiStatusTitle => 'Server';

  @override
  String get apiChecking => 'Checking connection…';

  @override
  String get apiReachable => 'Connected';

  @override
  String get apiUnreachable => 'Cannot reach the server';

  @override
  String get retry => 'Retry';

  @override
  String buildLabel(String mode) {
    return 'Build $mode';
  }

  @override
  String get signInTitle => 'Sign in';

  @override
  String get email => 'Email';

  @override
  String get password => 'Password';

  @override
  String get showPassword => 'Show password';

  @override
  String get hidePassword => 'Hide password';

  @override
  String get signInButton => 'Sign in';

  @override
  String get emailRequired => 'Enter your email address';

  @override
  String get emailInvalid => 'Enter a valid email address';

  @override
  String get passwordRequired => 'Enter your password';

  @override
  String get chooseCompany => 'Choose your company';

  @override
  String get chooseCompanyHelp =>
      'This email belongs to more than one company.';

  @override
  String get mfaTitle => 'Verification code';

  @override
  String get mfaHelp => 'Enter the 6-digit code from your authenticator app.';

  @override
  String get mfaCodeLabel => '6-digit code';

  @override
  String get mfaCodeInvalid => 'Enter the 6-digit code';

  @override
  String get verify => 'Verify';

  @override
  String get back => 'Back';

  @override
  String get errInvalidCredentials => 'Email or password is incorrect.';

  @override
  String get errInvalidCode =>
      'That code is wrong or has expired. Go back and sign in again.';

  @override
  String get errThrottled => 'Too many attempts. Wait a minute and try again.';

  @override
  String get errNetwork => 'No connection. Check your internet and try again.';

  @override
  String get errServer => 'Something went wrong on our side. Try again.';

  @override
  String get sessionExpired => 'Your session expired. Please sign in again.';

  @override
  String get signOut => 'Sign out';

  @override
  String roleLabel(String role) {
    return 'Role: $role';
  }

  @override
  String get offlineAccountNotice =>
      'Offline: showing your last known account details.';

  @override
  String get settings => 'Settings';

  @override
  String get customersTitle => 'Customers';

  @override
  String get customerDetailsTitle => 'Customer details';

  @override
  String get searchHint => 'Search name, city, email or phone';

  @override
  String get clearSearch => 'Clear search';

  @override
  String get filters => 'Filters';

  @override
  String get applyFilters => 'Apply';

  @override
  String get clearFilters => 'Clear filters';

  @override
  String get statusAll => 'All';

  @override
  String get statusLead => 'Lead';

  @override
  String get statusActive => 'Active';

  @override
  String get statusInactive => 'Inactive';

  @override
  String get showArchived => 'Show archived customers';

  @override
  String get archivedBadge => 'Archived';

  @override
  String get category => 'Category';

  @override
  String get city => 'City';

  @override
  String get tag => 'Tag';

  @override
  String get noCustomersTitle => 'No customers yet';

  @override
  String get noCustomersBody => 'Customers assigned to you will appear here.';

  @override
  String get noResultsTitle => 'No customers match';

  @override
  String get noResultsBody => 'Try a different search or clear the filters.';

  @override
  String offlineListNotice(String time) {
    return 'Offline: showing saved customers from $time.';
  }

  @override
  String get offlineListNoticeNoTime => 'Offline: showing saved customers.';

  @override
  String get offlineEmptyBody =>
      'Nothing saved on this device matches. Connect to load customers.';

  @override
  String offlineDetailNotice(String time) {
    return 'Offline: showing saved details from $time.';
  }

  @override
  String get loadMoreFailed => 'Couldn\'t load more. Tap to retry.';

  @override
  String get errCustomersNetwork =>
      'Can\'t load customers. Check your connection.';

  @override
  String get errCustomersServer => 'Something went wrong loading customers.';

  @override
  String get errCustomersForbidden =>
      'You don\'t have permission to view customers.';

  @override
  String get errCustomerNotFound => 'This customer isn\'t available anymore.';

  @override
  String get refreshFailedBanner =>
      'Couldn\'t refresh. Showing what was loaded before.';

  @override
  String get fieldPhone => 'Phone';

  @override
  String get fieldWebsite => 'Website';

  @override
  String get fieldAddress => 'Address';

  @override
  String get fieldCountry => 'Country';

  @override
  String get fieldSource => 'Source';

  @override
  String get fieldNotes => 'Notes';

  @override
  String get fieldTags => 'Tags';

  @override
  String get fieldStatus => 'Status';

  @override
  String get fieldCreated => 'Created';

  @override
  String get fieldUpdated => 'Updated';

  @override
  String get backToList => 'Back to customers';

  @override
  String get tasksTitle => 'Tasks';

  @override
  String get contactsTitle => 'Contacts';

  @override
  String get activityTitle => 'Activity';

  @override
  String get logActivity => 'Log activity';

  @override
  String get addContact => 'Add contact';

  @override
  String get editContact => 'Edit contact';

  @override
  String get addTask => 'Add task';

  @override
  String get newTask => 'New task';

  @override
  String get noContacts => 'No contacts yet.';

  @override
  String get noActivity => 'No activity yet. Log your first visit or call.';

  @override
  String get primaryBadge => 'Primary';

  @override
  String get typeVisit => 'Visit';

  @override
  String get typeCall => 'Call';

  @override
  String get typeMeeting => 'Meeting';

  @override
  String get typeNote => 'Note';

  @override
  String get fieldType => 'Type';

  @override
  String get fieldSummary => 'What happened?';

  @override
  String get fieldOutcome => 'Outcome (optional)';

  @override
  String get fieldContact => 'Contact (optional)';

  @override
  String get noContactChoice => 'No specific contact';

  @override
  String get save => 'Save';

  @override
  String get cancel => 'Cancel';

  @override
  String get fieldFullName => 'Full name';

  @override
  String get fieldJobTitle => 'Job title (optional)';

  @override
  String get fieldPhoneOptional => 'Phone (optional)';

  @override
  String get fieldEmailOptional => 'Email (optional)';

  @override
  String get fieldNotesOptional => 'Notes (optional)';

  @override
  String get fieldPrimary => 'Primary contact';

  @override
  String get taskTitleField => 'Title';

  @override
  String get taskDetailsField => 'Details (optional)';

  @override
  String get dueDateField => 'Due date (optional)';

  @override
  String get noDueDate => 'No due date';

  @override
  String get clearDate => 'Clear date';

  @override
  String get viewOpen => 'Open';

  @override
  String get viewOverdue => 'Overdue';

  @override
  String get viewDone => 'Done';

  @override
  String get markDone => 'Mark done';

  @override
  String get overdueBadge => 'Overdue';

  @override
  String dueOn(String date) {
    return 'Due $date';
  }

  @override
  String get noTasksOpen => 'No open tasks.';

  @override
  String get noTasksOverdue => 'Nothing is overdue.';

  @override
  String get noTasksDone => 'No completed tasks yet.';

  @override
  String get errRequired => 'This field is required';

  @override
  String get errInvalidPhone => 'Enter a valid phone number';

  @override
  String get errInvalidEmail => 'Enter a valid email address';

  @override
  String get errTooLong => 'Too long';

  @override
  String get errSaveNetwork =>
      'Couldn\'t save. Check your connection and try again.';

  @override
  String get errSaveInvalid =>
      'The server rejected some values. Check the form and try again.';

  @override
  String get errSaveForbidden => 'You don\'t have permission to do this.';

  @override
  String get errSaveThrottled =>
      'Too many requests. Wait a moment and try again.';

  @override
  String get errSaveServer => 'Something went wrong saving. Try again.';

  @override
  String get errConflict =>
      'Someone else changed this. The latest version is shown; review it and save again.';

  @override
  String get errTaskChanged =>
      'This task was changed elsewhere. The list was refreshed.';

  @override
  String get errSectionLoad => 'Couldn\'t load. Tap to retry.';

  @override
  String get activityLogged => 'Activity logged';

  @override
  String get taskCreated => 'Task created';

  @override
  String get contactSaved => 'Contact saved';

  @override
  String get taskCompleted => 'Task completed';

  @override
  String get loadMore => 'Load more';

  @override
  String get outboxTitle => 'Waiting to sync';

  @override
  String get outboxEmpty =>
      'Nothing is waiting. Everything you saved has reached the server.';

  @override
  String get outboxSavedOffline =>
      'No connection. Saved on this device and will be sent automatically.';

  @override
  String get outboxKindContact => 'New contact';

  @override
  String get outboxKindActivity => 'New activity';

  @override
  String get outboxKindTask => 'New task';

  @override
  String get outboxStatusPending => 'Waiting to send';

  @override
  String get outboxStatusFailed => 'Needs attention';

  @override
  String get outboxWillRetry => 'Will retry automatically.';

  @override
  String get outboxSyncNow => 'Send now';

  @override
  String get outboxDiscard => 'Discard';

  @override
  String get outboxDiscardConfirm =>
      'Discard this item? It has not been sent and cannot be recovered.';

  @override
  String outboxSignOutWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count items have not been sent yet and will be deleted if you sign out.',
      one: '1 item has not been sent yet and will be deleted if you sign out.',
    );
    return '$_temp0';
  }

  @override
  String get outboxSignOutAnyway => 'Sign out and delete';

  @override
  String get roleAdmin => 'Company admin';

  @override
  String get roleManager => 'Manager';

  @override
  String get roleRep => 'Sales representative';
}
