#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <string.h>

static char hiddenByWAOSVersion;

static BOOL skipContent(UIView *view) {
    return [view isKindOfClass:UITableViewCell.class] ||
           [view isKindOfClass:UICollectionViewCell.class] ||
           [view isKindOfClass:UINavigationBar.class] ||
           [view isKindOfClass:UITabBar.class];
}

// One shared matcher for the existing chat-list and acknowledgement-alert paths.
// Language-independent OS eligibility remains unchanged. Localized phrases
// are conservative candidates, not an exhaustive extraction from every IPA.
static BOOL isUpdateText(NSString *text) {
    if (![text isKindOfClass:NSString.class] || !text.length) return NO;
    NSString *normalized=[[text precomposedStringWithCanonicalMapping]
        stringByReplacingOccurrencesOfString:@"\u00a0" withString:@" "];
    normalized=[normalized stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"];
    // Match the OS-specific Hindi account-safety wording already used in rootful.
    BOOL accountSafety=[normalized containsString:@"सुरक्षित रखने के लिए"];
    if (accountSafety) {
        for (NSString *phrase in @[@"सॉफ़्टवेयर अपडेट", @"सॉफ्टवेयर अपडेट",
                                   @"सॉफ़्टवेयर को अपडेट", @"सॉफ्टवेयर को अपडेट"])
            if ([normalized containsString:phrase]) return YES;
    }
    for (NSString *phrase in @[
        // English
        @"iOS update required", @"update your software to protect your account", @"stop supporting this version of iOS", @"update your phone’s software", @"update your phone's software", @"update your phone to a newer version of iOS", @"stop supporting your version of iOS", @"update to the latest version of iOS", @"unsupported version of iOS",
        // Hindi
        @"iOS अपडेट करना ज़रूरी है", @"iOS अपडेट करना जरूरी है", @"आईओएस अपडेट करना ज़रूरी है", @"आईओएस अपडेट करना जरूरी है", @"अब iOS के पुराने वर्शन को सपोर्ट नहीं करता है", @"अपने फ़ोन को iOS के नए वर्शन पर अपडेट करें", @"अपने फ़ोन को नए iOS वर्शन से अपडेट करें", @"iOS के इस वर्शन को सपोर्ट करना बंद कर देगा",
        // Spanish
        @"Se requiere una actualización de iOS", @"Actualización de iOS necesaria", @"Actualiza tu teléfono a una versión más reciente de iOS", @"dejará de ser compatible con esta versión de iOS",
        // French
        @"Mise à jour d’iOS requise", @"Mise à jour d'iOS requise", @"Mise à jour iOS nécessaire", @"ne prendra plus en charge cette version d’iOS", @"mettez à jour votre téléphone vers une version plus récente d’iOS",
        // German
        @"iOS-Update erforderlich", @"iOS muss aktualisiert werden", @"aktualisiere dein Telefon auf eine neuere iOS-Version", @"diese iOS-Version nicht mehr unterstützen",
        // Italian
        @"Aggiornamento di iOS richiesto", @"È necessario aggiornare iOS", @"aggiorna il telefono a una versione più recente di iOS", @"non supporterà più questa versione di iOS",
        // Portuguese
        @"Atualização do iOS necessária", @"É necessário atualizar o iOS", @"atualize seu celular para uma versão mais recente do iOS", @"deixará de oferecer suporte a esta versão do iOS", @"deixará de suportar esta versão do iOS",
        // Dutch
        @"iOS-update vereist", @"iOS moet worden bijgewerkt", @"deze versie van iOS niet meer ondersteunen",
        // Polish
        @"Wymagana aktualizacja iOS", @"Zaktualizuj system iOS do nowszej wersji", @"przestanie obsługiwać tę wersję iOS",
        // Russian
        @"Требуется обновление iOS", @"Необходимо обновить iOS", @"перестанет поддерживать эту версию iOS",
        // Ukrainian
        @"Потрібне оновлення iOS", @"Необхідно оновити iOS", @"припинить підтримку цієї версії iOS",
        // Turkish
        @"iOS güncellemesi gerekiyor", @"iOS güncellemesi gerekli", @"bu iOS sürümünü desteklemeyi bırakacak",
        // Arabic
        @"يلزم تحديث iOS", @"تحديث iOS مطلوب", @"يجب تحديث iOS", @"سيتوقف عن دعم هذا الإصدار من iOS",
        // Urdu
        @"iOS اپ ڈیٹ درکار ہے", @"iOS کو اپ ڈیٹ کرنا ضروری ہے", @"iOS کے اس ورژن کو سپورٹ کرنا بند",
        // Bengali
        @"iOS আপডেট করা প্রয়োজন", @"iOS আপডেট করা প্রয়োজন", @"iOS আপডেট প্রয়োজন", @"iOS-এর এই সংস্করণটি আর সমর্থন করবে না",
        // Persian
        @"به‌روزرسانی iOS لازم است", @"به‌روزرسانی iOS ضروری است", @"این نسخه از iOS را دیگر پشتیبانی نخواهد کرد",
        // Indonesian
        @"Pembaruan iOS diperlukan", @"iOS perlu diperbarui", @"berhenti mendukung versi iOS ini",
        // Malay
        @"Kemas kini iOS diperlukan", @"iOS perlu dikemas kini", @"berhenti menyokong versi iOS ini",
        // Vietnamese
        @"Cần cập nhật iOS", @"Yêu cầu cập nhật iOS", @"ngừng hỗ trợ phiên bản iOS này",
        // Thai
        @"จำเป็นต้องอัปเดต iOS", @"ต้องอัปเดต iOS", @"จะหยุดรองรับ iOS เวอร์ชันนี้",
        // Chinese simplified
        @"需要更新iOS", @"需要更新 iOS", @"需要升级 iOS", @"不再支持此版本的 iOS", @"不再支持此 iOS 版本",
        // Chinese traditional
        @"需要更新iOS", @"需要更新 iOS", @"需要升級 iOS", @"不再支援此版本的 iOS", @"不再支援此 iOS 版本",
        // Japanese
        @"iOSのアップデートが必要", @"iOS のアップデートが必要", @"iOSをアップデートする必要があります", @"このバージョンのiOSのサポートを終了",
        // Korean
        @"iOS 업데이트 필요", @"iOS를 업데이트해야 합니다", @"이 iOS 버전에 대한 지원을 중단",
        // Swedish
        @"iOS-uppdatering krävs", @"Du måste uppdatera iOS", @"slutar stödja den här versionen av iOS",
        // Norwegian
        @"iOS-oppdatering kreves", @"Du må oppdatere iOS", @"slutter å støtte denne versjonen av iOS",
        // Danish
        @"iOS-opdatering påkrævet", @"Du skal opdatere iOS", @"stopper med at understøtte denne version af iOS",
        // Finnish
        @"iOS-päivitys vaaditaan", @"iOS on päivitettävä", @"lopettaa tämän iOS-version tukemisen",
        // Greek
        @"Απαιτείται ενημέρωση iOS", @"Πρέπει να ενημερώσετε το iOS", @"θα σταματήσει να υποστηρίζει αυτήν την έκδοση του iOS",
        // Romanian
        @"Este necesară actualizarea iOS", @"Actualizare iOS necesară", @"nu va mai accepta această versiune de iOS",
        // Czech
        @"Je vyžadována aktualizace iOS", @"Je nutné aktualizovat iOS", @"přestane podporovat tuto verzi iOS",
        // Hebrew
        @"נדרש עדכון iOS", @"יש לעדכן את iOS", @"יפסיק לתמוך בגרסה זו של iOS",
        // Tamil
        @"iOS புதுப்பிப்பு தேவை", @"iOS ஐப் புதுப்பிக்க வேண்டும்",
        // Telugu
        @"iOS అప్‌డేట్ అవసరం", @"iOSను అప్‌డేట్ చేయాలి",
        // Marathi
        @"iOS अपडेट करणे आवश्यक आहे", @"iOS अपडेट आवश्यक आहे",
        // Gujarati
        @"iOS અપડેટ જરૂરી છે", @"iOS અપડેટ કરવું જરૂરી છે",
        // Punjabi
        @"iOS ਅੱਪਡੇਟ ਦੀ ਲੋੜ ਹੈ", @"iOS ਨੂੰ ਅੱਪਡੇਟ ਕਰਨਾ ਜ਼ਰੂਰੀ ਹੈ",
        // Kannada
        @"iOS ಅಪ್‌ಡೇಟ್ ಅಗತ್ಯವಿದೆ", @"iOS ಅನ್ನು ಅಪ್‌ಡೇಟ್ ಮಾಡಬೇಕು",
        // Malayalam
        @"iOS അപ്‌ഡേറ്റ് ആവശ്യമാണ്", @"iOS അപ്‌ഡേറ്റ് ചെയ്യേണ്ടതുണ്ട്",
        // Swahili
        @"Sasisho la iOS linahitajika", @"iOS inahitaji kusasishwa",
        // Filipino
        @"Kailangan ang update ng iOS", @"Kailangang i-update ang iOS"
    ]) {
        NSString *candidate=[[phrase precomposedStringWithCanonicalMapping]
            stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"];
        if ([normalized rangeOfString:candidate options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location!=NSNotFound)
            return YES;
    }
    return NO;
}

static BOOL isAcknowledgement(NSString *title) {
    if (!title.length) return NO;
    NSString *candidate=[title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    for (NSString *label in @[@"OK", @"Dismiss", @"Okay", @"ठीक है", @"Aceptar", @"Entendido",
        @"D'accord", @"Fermer", @"Schließen", @"Verstanden", @"Va bene", @"Fechar", @"Entendi",
        @"Sluiten", @"Zamknij", @"Закрыть", @"Понятно", @"Закрити", @"Tamam", @"حسنًا", @"موافق",
        @"ٹھیک ہے", @"ঠিক আছে", @"باشه", @"Tutup", @"Đã hiểu", @"ตกลง", @"确定", @"確認",
        @"確定", @"好", @"閉じる", @"了解", @"확인", @"Stäng", @"Lukk", @"Luk", @"Sulje",
        @"Εντάξει", @"Închide", @"Zavřít", @"אישור", @"சரி", @"సరే", @"ठीक आहे", @"બરાબર",
        @"ਠੀਕ ਹੈ", @"ಸರಿ", @"ശരി", @"Sawa", @"Sige"])
        if ([candidate caseInsensitiveCompare:label]==NSOrderedSame) return YES;
    return NO;
}

static BOOL containsUpdateMessage(UIView *view, NSUInteger depth) {
    // The root may itself be a banner cell; only skip nested cells so the walk
    // does not recurse into every chat row.
    if (!view || depth > 10) return NO;
    if (depth > 0 && skipContent(view)) return NO;
    NSString *text=nil;
    if ([view isKindOfClass:UILabel.class]) text=((UILabel *)view).text;
    else if ([view isKindOfClass:UITextView.class]) text=((UITextView *)view).text;
    if (isUpdateText(text)) return YES;
    for (UIView *child in view.subviews)
        if (containsUpdateMessage(child,depth+1)) return YES;
    return NO;
}

static BOOL isNoticeView(UIView *view) {
    NSString *name=NSStringFromClass(view.class);
    return [name containsString:@"Banner"] || [name containsString:@"Notice"] || [name containsString:@"Promotion"];
}

static BOOL isChatList(UIViewController *controller) {
    NSString *name=NSStringFromClass(controller.class);
    return [name containsString:@"ChatList"] && ![name containsString:@"Conversation"];
}

static void updateBanners(UIView *view, NSUInteger depth) {
    // The periodic chat-list walk still skips cells for speed (it would other-
    // wise traverse every chat row on each layout). Cell-hosted banners are
    // instead caught by the event-driven didMoveToWindow path below, which
    // starts at the banner view itself.
    if (!view || depth > 12 || skipContent(view)) return;
    if (isNoticeView(view)) {
        BOOL owned=objc_getAssociatedObject(view,&hiddenByWAOSVersion)!=nil;
        if (containsUpdateMessage(view,0)) {
            if (!view.hidden) {
                objc_setAssociatedObject(view,&hiddenByWAOSVersion,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                view.hidden=YES;
            }
            return;
        }
        if (owned) {
            objc_setAssociatedObject(view,&hiddenByWAOSVersion,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.hidden=NO;
        }
    }
    for (UIView *child in view.subviews) updateBanners(child,depth+1);
}

static BOOL bannerIneligible(id receiver, SEL command) { return NO; }
static BOOL bannerPlatformSupported(id receiver, SEL command) { return YES; }
static void ignoreExpiryWarning(id receiver, SEL command, id sender) {}
static void ignoreDatedExpiryWarning(id receiver, SEL command, id sender, id date) {}

static void installNoticeMethod(Class cls, SEL selector, IMP replacement, unsigned int arguments, BOOL returnsBool) {
    Method method=cls ? class_getInstanceMethod(cls,selector) : NULL;
    if (!method || method_getNumberOfArguments(method)!=arguments) return;
    char type[32]={0};
    method_getReturnType(method,type,sizeof(type));
    if (returnsBool ? (strcmp(type,"B") && strcmp(type,"c")) : strcmp(type,"v")) return;
    for (unsigned int i=2;i<arguments;i++) {
        method_getArgumentType(method,i,type,sizeof(type));
        if (type[0]!='@' || type[1]=='?') return;
    }
    class_replaceMethod(cls,selector,replacement,method_getTypeEncoding(method));
}

void WAInstallExpiryWarningFilter(void) {
    Class root=NSClassFromString(@"WARootViewController");
    installNoticeMethod(root,NSSelectorFromString(@"showWarningIfBuildExpiredFrom:"),(IMP)ignoreExpiryWarning,3,NO);
    installNoticeMethod(root,NSSelectorFromString(@"showWarningIfBuildExpiredFrom:appExpirationDate:"),(IMP)ignoreDatedExpiryWarning,4,NO);
}

// Decision-level spoof (gated by its own toggle, separate from the view hide
// below). Make WhatsApp's own banner model report that the platform is
// supported and the banner is not eligible, so its code never decides to build
// the "iOS update required" banner in the first place. The deprecation banner
// reports an unsupported platform from a cached server flag the OS spoof cannot
// clear, so force supportedPlatform YES (platform is fine) and isEligible /
// isNotifiable NO. The green chat-list banner is a sibling class, so cover both
// by name. This is spoofing the decision, not hiding the rendered view.
void WAInstallBannerEligibilitySpoof(void) {
    for (NSString *name in @[@"WADeprecationBanner",@"WABannersMain.GreenAlertBanner"]) {
        Class cls=NSClassFromString(name);
        installNoticeMethod(cls,NSSelectorFromString(@"isEligible"),(IMP)bannerIneligible,2,YES);
        installNoticeMethod(cls,NSSelectorFromString(@"isNotifiable"),(IMP)bannerIneligible,2,YES);
        installNoticeMethod(cls,NSSelectorFromString(@"supportedPlatform"),(IMP)bannerPlatformSupported,2,YES);
    }
}

// Manager-level drop (its own toggle, default off). This is NOT a spoof: by the
// time WATopBannerManager is handed the banner, WhatsApp has already decided to
// show it. Intercept addBanner: and refuse the deprecation / green update banner
// before any cell is built, whatever a cached server flag says. A drop, not a
// hide of a rendered view and not a decision spoof. Named-class hook only.
void WAInstallBannerManagerFilter(void) {
    Class manager=NSClassFromString(@"WATopBannerManager");
    SEL add=NSSelectorFromString(@"addBanner:");
    Method method=manager ? class_getInstanceMethod(manager,add) : NULL;
    if (!method) return;
    IMP original=method_getImplementation(method);
    method_setImplementation(method,imp_implementationWithBlock(^(id receiver, id banner) {
        if (banner) {
            NSString *name=NSStringFromClass(object_getClass(banner));
            if ([name isEqualToString:@"WADeprecationBanner"] || [name containsString:@"GreenAlertBanner"]) return;
        }
        ((void (*)(id,SEL,id))original)(receiver,add,banner);
    }));
}

// Run after the chat list lays out its notices, including notices added after
// launch. This path ONLY hides the rendered banner view; the decision-level
// spoof above is separate and gated by a different toggle.
void WAInstallChatListBannerFilter(void) {
    SEL attached=@selector(didMoveToWindow);
    Method move=class_getInstanceMethod(UIView.class,attached);
    IMP previous=method_getImplementation(move);
    method_setImplementation(move,imp_implementationWithBlock(^(UIView *view) {
        ((void (*)(id,SEL))previous)(view,attached);
        if (!view.window || !isNoticeView(view)) return;
        for (UIResponder *parent=view.nextResponder;parent;parent=parent.nextResponder) {
            // Bail inside a nav/tab bar, but NOT inside a cell: the chat-list
            // update banner lives in a cell, and bailing there was why a
            // dynamically-added banner was never hidden.
            if ([parent isKindOfClass:UINavigationBar.class] || [parent isKindOfClass:UITabBar.class]) return;
            if ([parent isKindOfClass:UIViewController.class]) {
                if (isChatList((UIViewController *)parent)) updateBanners(view,0);
                return;
            }
        }
    }));
    SEL selector=@selector(viewDidLayoutSubviews);
    Method method=class_getInstanceMethod(UIViewController.class,selector);
    if (!method) return;
    IMP original=method_getImplementation(method);
    IMP replacement=imp_implementationWithBlock(^(UIViewController *controller) {
        ((void (*)(id,SEL))original)(controller,selector);
        if (isChatList(controller))
            updateBanners(controller.viewIfLoaded,0);
    });
    method_setImplementation(method,replacement);
}

void WAInstallUpdateAlertFilter(BOOL alerts, BOOL screens) {
    if (!alerts && !screens) return;
    SEL present=@selector(presentViewController:animated:completion:);
    Method method=class_getInstanceMethod(UIViewController.class,present);
    IMP original=method_getImplementation(method);
    method_setImplementation(method,imp_implementationWithBlock(^(UIViewController *sender, UIViewController *target, BOOL animated, void (^completion)(void)) {
        if (screens && target) {
            NSString *name=NSStringFromClass(object_getClass(target));
            if ([@[@"WAExpiredBuildViewController",@"WABuildExpiredViewController",
                   @"WAOSDeprecatedViewController",@"WAPlatformDeprecatedViewController",
                   @"WAUnsupportedOSViewController"] containsObject:name]) {
                if (completion) completion();
                return;
            }
        }
        if (alerts && [target isKindOfClass:UIAlertController.class]) {
            UIAlertController *alert=(UIAlertController *)target;
            UIAlertAction *button=alert.actions.firstObject;
            if (alert.preferredStyle==UIAlertControllerStyleAlert && alert.actions.count==1 &&
                !alert.textFields.count && isAcknowledgement(button.title) &&
                (isUpdateText(alert.title) || isUpdateText(alert.message))) {
                if (completion) completion();
                return;
            }
        }
        ((void (*)(id,SEL,id,BOOL,void (^)(void)))original)(sender,present,target,animated,completion);
    }));
}

