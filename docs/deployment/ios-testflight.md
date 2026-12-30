# Elix iOS TestFlight 發布

在 macOS Terminal 從 repo 根目錄執行 scripts/release/elix_testflight.sh。
此腳本取代先前 22 支依日期命名的 TestFlight 發布腳本；舊腳本可從 git commit
59cefe03 查閱。舊文件中的發布紀錄保留歷史事實，新的發布一律使用以下流程。

## 使用方式

    # 唯讀檢查 git、版號、環境設定與匯出 plist
    bash scripts/release/elix_testflight.sh --preflight

    # 預設只建置並驗證 production，不上傳
    bash scripts/release/elix_testflight.sh
    make ios-testflight

    # Staging
    bash scripts/release/elix_testflight.sh --env staging

    # 重新驗證既有建置
    bash scripts/release/elix_testflight.sh --verify-only

    # 更新 pubspec 的 build number（Asia/Taipei，YYYYMMDDNN）
    bash scripts/release/elix_testflight.sh --bump-build
    # 檢查差異並 commit ansible_node/app/pubspec.yaml 後再發布

    # 取得 HC 同意後，明確上傳
    bash scripts/release/elix_testflight.sh --upload
    # 如需上傳先前同一 commit、同一環境且已驗證的建置
    bash scripts/release/elix_testflight.sh --upload --reuse-build

## 檢查流程

1. Git 必須是乾淨的 commit，包含暫存、未暫存及未追蹤檔案的檢查。
2. Production 使用 ansible_node/app/config/testflight_prod.json；staging 使用
   ansible_node/app/config/testflight.json，並啟用 passport pilot。
3. 執行完整 flutter analyze、使用所選環境設定的完整 flutter test，以及
   根目錄 make test-flutter（app 與 ansible_core packages）。Staging 另跑
   passport pilot 測試。全新 worktree 缺少套件時會先取得依賴。
4. flutter build ipa --release 直接讀取 ansible_node/app/pubspec.yaml 的版本。
   匯出使用 ios/ExportOptions-TestFlight.plist 的副本，設定
   manageAppVersionAndBuildNumber=false 以固定版本。
5. 檢查 IPA 與 archive 的 bundle ID、版本、簽章、entitlements 和內嵌環境設定。
   production 與 staging 都會檢查匯出的 IPA：signed entitlements 與
   embedded.mobileprovision 的 App Attest 必須為 production；associated domains
   必須包含 applinks:elix.cool 與 webcredentials:elix.cool，且不可包含
   dev.elix.cool 或 relay-dev.elix.cool；Info.plist 的 NSAllowsLocalNetworking
   必須是 Boolean false，且不可有 NSAllowsArbitraryLoads；另檢查 APNs production、
   get-task-allow false、application identifier 與 NFC TAG。
6. 只有 --upload 會使用 ios/ExportOptions-TestFlight-Upload.plist，並要求在
   終端機輸入 build number。例外參數見 --help，只能在 HC 同意後使用。

輸出與 logs 位於 deliverables/ios/。--preflight 不執行 Flutter 測試。
上傳至 TestFlight 後，仍須到
[App Store Connect](https://appstoreconnect.apple.com/apps/6792972380/testflight/ios)
確認 Apple 處理結果及測試者可用性。

## 版本基準

pubspec.yaml 目前記錄最新已知的 production 上傳版本 1.0.17+2026122701。
本機保留的發布紀錄顯示，2026122601 與 2026122701 都使用
config/testflight_prod.json 建置，並成功上傳至 com.reviz.elix 的 TestFlight；
2026122701 對應 commit 59cefe03，於 2026-12-27 上傳。
下次上傳必須高於 App Store Connect 上所有既有 build。--bump-build
會產生更高的版本，但仍須人工核對 App Store Connect。

## 手機直接安裝

ansible_node/app/scripts/install_ios_prod_release.sh 與
ansible_node/app/scripts/install_ios_staging_release.sh 是另外的手機直接安裝腳本，
不屬於這個 TestFlight 流程。
