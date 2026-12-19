# أيقونات وشاشة بدء مؤقتة

مُولدة من `assets/logo-temp.webp` المؤقت بقرار المستخدم، وليست هوية نهائية. عند اعتماد الهوية الاحترافية: استبدل المصدر، أعد توليد أيقونات Android mipmap وiOS AppIcon وصور LaunchImage وlaunch_image، وحدّث اختبار `test/app_icons_test.dart`.

Android: بجانب أيقونات legacy توجد adaptive icon (`mipmap-anydpi-v26/ic_launcher.xml`: خلفية `#00594B` من لون اللوجو + `ic_launcher_foreground.png` لكل كثافة بحجم 108dp مضروبًا في الكثافة، الشعار داخل منطقة الأمان، وطبقة monochrome لأيقونات الثيمات) وsplash لأندرويد 12+ في `values-v31`/`values-night-v31`. الـ foregrounds مولدة بعزل الشعار الذهبي عن خلفية اللوجو؛ أعد توليدها معًا عند تغيير الهوية.
