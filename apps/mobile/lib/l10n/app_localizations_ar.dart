// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get appName => 'إدارة المبيعات الميدانية';

  @override
  String get welcomeTitle => 'مرحبًا';

  @override
  String get welcomeBody => 'عملاؤك وزياراتك ومهامك في مكان واحد.';

  @override
  String get language => 'اللغة';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageArabic => 'العربية';

  @override
  String get apiStatusTitle => 'الخادم';

  @override
  String get apiChecking => 'جارٍ التحقق من الاتصال…';

  @override
  String get apiReachable => 'متصل';

  @override
  String get apiUnreachable => 'تعذر الوصول إلى الخادم';

  @override
  String get retry => 'إعادة المحاولة';

  @override
  String buildLabel(String mode) {
    return 'الإصدار $mode';
  }

  @override
  String get signInTitle => 'تسجيل الدخول';

  @override
  String get email => 'البريد الإلكتروني';

  @override
  String get password => 'كلمة المرور';

  @override
  String get showPassword => 'إظهار كلمة المرور';

  @override
  String get hidePassword => 'إخفاء كلمة المرور';

  @override
  String get signInButton => 'تسجيل الدخول';

  @override
  String get emailRequired => 'أدخل بريدك الإلكتروني';

  @override
  String get emailInvalid => 'أدخل بريدًا إلكترونيًا صحيحًا';

  @override
  String get passwordRequired => 'أدخل كلمة المرور';

  @override
  String get chooseCompany => 'اختر شركتك';

  @override
  String get chooseCompanyHelp => 'هذا البريد الإلكتروني مرتبط بأكثر من شركة.';

  @override
  String get mfaTitle => 'رمز التحقق';

  @override
  String get mfaHelp => 'أدخل الرمز المكوّن من 6 أرقام من تطبيق المصادقة.';

  @override
  String get mfaCodeLabel => 'رمز من 6 أرقام';

  @override
  String get mfaCodeInvalid => 'أدخل الرمز المكوّن من 6 أرقام';

  @override
  String get verify => 'تحقق';

  @override
  String get back => 'رجوع';

  @override
  String get errInvalidCredentials =>
      'البريد الإلكتروني أو كلمة المرور غير صحيحة.';

  @override
  String get errInvalidCode =>
      'الرمز غير صحيح أو منتهي الصلاحية. ارجع وسجّل الدخول من جديد.';

  @override
  String get errThrottled => 'محاولات كثيرة. انتظر دقيقة ثم حاول مرة أخرى.';

  @override
  String get errNetwork => 'لا يوجد اتصال. تحقق من الإنترنت وحاول مرة أخرى.';

  @override
  String get errServer => 'حدث خطأ من جانبنا. حاول مرة أخرى.';

  @override
  String get sessionExpired => 'انتهت جلستك. يرجى تسجيل الدخول من جديد.';

  @override
  String get signOut => 'تسجيل الخروج';

  @override
  String roleLabel(String role) {
    return 'الدور: $role';
  }

  @override
  String get offlineAccountNotice =>
      'غير متصل: تُعرض آخر بيانات معروفة لحسابك.';

  @override
  String get settings => 'الإعدادات';

  @override
  String get customersTitle => 'العملاء';

  @override
  String get customerDetailsTitle => 'تفاصيل العميل';

  @override
  String get searchHint => 'ابحث بالاسم أو المدينة أو البريد أو الهاتف';

  @override
  String get clearSearch => 'مسح البحث';

  @override
  String get filters => 'عوامل التصفية';

  @override
  String get applyFilters => 'تطبيق';

  @override
  String get clearFilters => 'مسح التصفية';

  @override
  String get statusAll => 'الكل';

  @override
  String get statusLead => 'محتمل';

  @override
  String get statusActive => 'نشط';

  @override
  String get statusInactive => 'غير نشط';

  @override
  String get showArchived => 'عرض العملاء المؤرشفين';

  @override
  String get archivedBadge => 'مؤرشف';

  @override
  String get category => 'الفئة';

  @override
  String get city => 'المدينة';

  @override
  String get tag => 'الوسم';

  @override
  String get noCustomersTitle => 'لا يوجد عملاء بعد';

  @override
  String get noCustomersBody => 'سيظهر هنا العملاء المسندون إليك.';

  @override
  String get noResultsTitle => 'لا يوجد عملاء مطابقون';

  @override
  String get noResultsBody => 'جرّب بحثًا مختلفًا أو امسح التصفية.';

  @override
  String offlineListNotice(String time) {
    return 'غير متصل: تُعرض قائمة العملاء المحفوظة من $time.';
  }

  @override
  String get offlineListNoticeNoTime =>
      'غير متصل: تُعرض قائمة العملاء المحفوظة.';

  @override
  String get offlineEmptyBody =>
      'لا يوجد شيء محفوظ على هذا الجهاز يطابق طلبك. اتصل بالإنترنت لتحميل العملاء.';

  @override
  String offlineDetailNotice(String time) {
    return 'غير متصل: تُعرض التفاصيل المحفوظة من $time.';
  }

  @override
  String get loadMoreFailed => 'تعذر تحميل المزيد. اضغط لإعادة المحاولة.';

  @override
  String get errCustomersNetwork => 'تعذر تحميل العملاء. تحقق من اتصالك.';

  @override
  String get errCustomersServer => 'حدث خطأ أثناء تحميل العملاء.';

  @override
  String get errCustomersForbidden => 'ليس لديك صلاحية عرض العملاء.';

  @override
  String get errCustomerNotFound => 'هذا العميل لم يعد متاحًا.';

  @override
  String get refreshFailedBanner =>
      'تعذر التحديث. تُعرض البيانات المحمّلة سابقًا.';

  @override
  String get fieldPhone => 'الهاتف';

  @override
  String get fieldWebsite => 'الموقع الإلكتروني';

  @override
  String get fieldAddress => 'العنوان';

  @override
  String get fieldCountry => 'الدولة';

  @override
  String get fieldSource => 'المصدر';

  @override
  String get fieldNotes => 'ملاحظات';

  @override
  String get fieldTags => 'الوسوم';

  @override
  String get fieldStatus => 'الحالة';

  @override
  String get fieldCreated => 'تاريخ الإنشاء';

  @override
  String get fieldUpdated => 'آخر تحديث';

  @override
  String get backToList => 'العودة إلى العملاء';

  @override
  String get tasksTitle => 'المهام';

  @override
  String get contactsTitle => 'جهات الاتصال';

  @override
  String get activityTitle => 'النشاط';

  @override
  String get logActivity => 'تسجيل نشاط';

  @override
  String get addContact => 'إضافة جهة اتصال';

  @override
  String get editContact => 'تعديل جهة الاتصال';

  @override
  String get addTask => 'إضافة مهمة';

  @override
  String get newTask => 'مهمة جديدة';

  @override
  String get noContacts => 'لا توجد جهات اتصال بعد.';

  @override
  String get noActivity => 'لا يوجد نشاط بعد. سجّل أول زيارة أو مكالمة.';

  @override
  String get primaryBadge => 'أساسية';

  @override
  String get typeVisit => 'زيارة';

  @override
  String get typeCall => 'مكالمة';

  @override
  String get typeMeeting => 'اجتماع';

  @override
  String get typeNote => 'ملاحظة';

  @override
  String get fieldType => 'النوع';

  @override
  String get fieldSummary => 'ماذا حدث؟';

  @override
  String get fieldOutcome => 'النتيجة (اختياري)';

  @override
  String get fieldContact => 'جهة الاتصال (اختياري)';

  @override
  String get noContactChoice => 'بدون جهة اتصال محددة';

  @override
  String get save => 'حفظ';

  @override
  String get cancel => 'إلغاء';

  @override
  String get fieldFullName => 'الاسم الكامل';

  @override
  String get fieldJobTitle => 'المسمى الوظيفي (اختياري)';

  @override
  String get fieldPhoneOptional => 'الهاتف (اختياري)';

  @override
  String get fieldEmailOptional => 'البريد الإلكتروني (اختياري)';

  @override
  String get fieldNotesOptional => 'ملاحظات (اختياري)';

  @override
  String get fieldPrimary => 'جهة اتصال أساسية';

  @override
  String get taskTitleField => 'العنوان';

  @override
  String get taskDetailsField => 'التفاصيل (اختياري)';

  @override
  String get dueDateField => 'تاريخ الاستحقاق (اختياري)';

  @override
  String get noDueDate => 'بدون تاريخ استحقاق';

  @override
  String get clearDate => 'مسح التاريخ';

  @override
  String get viewOpen => 'مفتوحة';

  @override
  String get viewOverdue => 'متأخرة';

  @override
  String get viewDone => 'مكتملة';

  @override
  String get markDone => 'تم الإنجاز';

  @override
  String get overdueBadge => 'متأخرة';

  @override
  String dueOn(String date) {
    return 'الاستحقاق $date';
  }

  @override
  String get noTasksOpen => 'لا توجد مهام مفتوحة.';

  @override
  String get noTasksOverdue => 'لا توجد مهام متأخرة.';

  @override
  String get noTasksDone => 'لا توجد مهام مكتملة بعد.';

  @override
  String get errRequired => 'هذا الحقل مطلوب';

  @override
  String get errInvalidPhone => 'أدخل رقم هاتف صحيحًا';

  @override
  String get errInvalidEmail => 'أدخل بريدًا إلكترونيًا صحيحًا';

  @override
  String get errTooLong => 'النص طويل جدًا';

  @override
  String get errSaveNetwork => 'تعذر الحفظ. تحقق من اتصالك وحاول مرة أخرى.';

  @override
  String get errSaveInvalid =>
      'رفض الخادم بعض القيم. راجع النموذج وحاول مرة أخرى.';

  @override
  String get errSaveForbidden => 'ليس لديك صلاحية لتنفيذ هذا الإجراء.';

  @override
  String get errSaveThrottled => 'طلبات كثيرة. انتظر قليلًا ثم حاول مرة أخرى.';

  @override
  String get errSaveServer => 'حدث خطأ أثناء الحفظ. حاول مرة أخرى.';

  @override
  String get errConflict =>
      'قام شخص آخر بتغيير هذا العنصر. تُعرض أحدث نسخة؛ راجعها واحفظ مرة أخرى.';

  @override
  String get errTaskChanged =>
      'تم تغيير هذه المهمة في مكان آخر. جرى تحديث القائمة.';

  @override
  String get errSectionLoad => 'تعذر التحميل. اضغط لإعادة المحاولة.';

  @override
  String get activityLogged => 'تم تسجيل النشاط';

  @override
  String get taskCreated => 'تمت إضافة المهمة';

  @override
  String get contactSaved => 'تم حفظ جهة الاتصال';

  @override
  String get taskCompleted => 'تم إنجاز المهمة';

  @override
  String get loadMore => 'عرض المزيد';

  @override
  String get outboxTitle => 'بانتظار المزامنة';

  @override
  String get outboxEmpty => 'لا يوجد شيء معلّق. كل ما حفظته وصل إلى الخادم.';

  @override
  String get outboxSavedOffline =>
      'لا يوجد اتصال. تم الحفظ على هذا الجهاز وسيُرسل تلقائياً.';

  @override
  String get outboxKindContact => 'جهة اتصال جديدة';

  @override
  String get outboxKindActivity => 'نشاط جديد';

  @override
  String get outboxKindTask => 'مهمة جديدة';

  @override
  String get outboxStatusPending => 'بانتظار الإرسال';

  @override
  String get outboxStatusFailed => 'يحتاج إلى انتباهك';

  @override
  String get outboxWillRetry => 'ستُعاد المحاولة تلقائياً.';

  @override
  String get outboxSyncNow => 'أرسل الآن';

  @override
  String get outboxDiscard => 'تجاهل';

  @override
  String get outboxDiscardConfirm =>
      'هل تريد تجاهل هذا العنصر؟ لم يُرسل بعد ولا يمكن استرجاعه.';

  @override
  String outboxSignOutWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'هناك $count عنصراً لم يُرسل بعد وسيُحذف إذا سجّلت الخروج.',
      few: 'هناك $count عناصر لم تُرسل بعد وستُحذف إذا سجّلت الخروج.',
      two: 'هناك عنصران لم يُرسلا بعد وسيُحذفان إذا سجّلت الخروج.',
      one: 'هناك عنصر واحد لم يُرسل بعد وسيُحذف إذا سجّلت الخروج.',
    );
    return '$_temp0';
  }

  @override
  String get outboxSignOutAnyway => 'سجّل الخروج واحذف';

  @override
  String get roleAdmin => 'مدير الشركة';

  @override
  String get roleManager => 'مدير';

  @override
  String get roleRep => 'مندوب مبيعات';
}
