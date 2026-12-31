
import common from '@ohos.app.ability.common';
import { webview } from '@kit.ArkWeb'
import { SessionInput } from '../bridge/SessionInput'
import { Verification } from '../bridge/Verification'
import { AgreementWebView } from '../bridge/AgreementWebView'
import { FeedbackWebView, FeedbackWebViewHost } from '../bridge/FeedbackWebView'
import { FlutterPage } from '@ohos/flutter_ohos'

let storage = LocalStorage.getShared()
const EVENT_BACK_PRESS = 'EVENT_BACK_PRESS'

@Entry(storage)
@Component
struct Index {
  private context = getContext(this) as common.UIAbilityContext
  @LocalStorageLink('viewId') viewId: string = "";

  @StorageLink('osmiumVerificationUrl') challenge: string = ''
  @StorageLink('osmiumAgreementUrl') agreementUrl: string = ''
  @StorageLink('osmiumAgreementTitle') agreementTitle: string = ''
  @StorageLink('osmiumFeedbackUrl') feedbackUrl: string = ''
  @StorageLink('osmiumFeedbackSuggest') feedbackSuggest: boolean = false
  @StorageLink('osmiumFeedbackPopupUrl') feedbackPopupUrl: string = ''
  private web = new webview.WebviewController()
  private agreementWeb = new webview.WebviewController()
  private feedbackWeb = new webview.WebviewController()
  private feedbackPopupWeb = new webview.WebviewController()
  private feedbackHost = new FeedbackWebViewHost(this.context)

  @Builder
  launchScreen() {
    Stack() {
      Image($r('app.media.icon')).width(128).height(128).objectFit(ImageFit.Contain)
    }
    .width('100%').height('100%')
    .backgroundColor($r('app.color.start_window_background'))
    .transition(TransitionEffect.OPACITY.animation({ duration: 220, curve: Curve.EaseOut }))
  }

  build() {
    Stack() {
      FlutterPage({ viewId: this.viewId, splashScreenView: this.launchScreen })
      if (this.challenge.length > 0) {
        Column() {
          Row() {
            Button('×', { type: ButtonType.Circle })
              .onClick(() => Verification.close(false))
            Text($r('app.string.captcha_title')).fontSize(18).margin({ left: 14 })
            Blank()
            Button('↻', { type: ButtonType.Circle }).onClick(() => this.web.refresh())
          }.width('100%').padding(12)
          Web({ src: this.challenge, controller: this.web })
            .width('100%').layoutWeight(1)
            .javaScriptAccess(true).domStorageAccess(true).fileAccess(false)
            .onLoadIntercept((event) => {
              return event !== undefined && event.data.isMainFrame() &&
                Verification.intercept(event.data.getRequestUrl())
            })
            .onPageBegin((event) => {
              if (event) Verification.intercept(event.url)
            })
        }
        .width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_background'))
        .padding({ top: 40, bottom: 24 })
      } else if (this.agreementUrl.length > 0) {
        Column() {
          Row() {
            Text(this.agreementTitle).layoutWeight(1).fontSize(18).fontColor(Color.Black).maxLines(1)
            Button('↻', { type: ButtonType.Circle }).onClick(() => this.agreementWeb.refresh())
            Button('×', { type: ButtonType.Circle }).margin({ left: 10 }).onClick(() => AgreementWebView.close())
          }.width('100%').padding(12)
          Web({ src: this.agreementUrl, controller: this.agreementWeb })
            .width('100%').layoutWeight(1)
            .javaScriptAccess(false).domStorageAccess(false).fileAccess(false)
            .multiWindowAccess(false).darkMode(WebDarkMode.Off)
            .onLoadIntercept((event) => {
              if (!event) return true
              return !event.data.isMainFrame() || event.data.getRequestUrl() !== this.agreementUrl
            })
        }
        .width('100%').height('100%').backgroundColor(Color.White)
        .padding({ top: 40, bottom: 24 })
      } else if (this.feedbackUrl.length > 0) {
        Stack() {
          Column() {
            Row() {
              Blank()
              Text(this.feedbackSuggest ? $r('app.string.feedback_suggest') : $r('app.string.feedback_title')).fontSize(18)
              Blank()
              Button('×', { type: ButtonType.Circle })
                .onClick(() => FeedbackWebView.close())
            }.width('100%').padding(12)
            Web({ src: this.feedbackUrl, controller: this.feedbackWeb })
              .width('100%').layoutWeight(1)
              .javaScriptAccess(true).domStorageAccess(true).fileAccess(false)
              .javaScriptProxy({ object: this.feedbackHost, name: 'OsmiumFeedbackHost',
                methodList: ['postMessage', 'saveAttachment'], controller: this.feedbackWeb })
              .onShowFileSelector((event) => {
                if (!event) return false
                const result = event.result
                FeedbackWebView.choose(this.context, event.fileSelector.getMode() === FileSelectorMode.FileOpenMultipleMode)
                  .then((files: string[]) => result.handleFileList(files))
                return true
              })
              .onLoadIntercept((event) => event !== undefined && FeedbackWebView.intercept(
                event.data.getRequestUrl(), event.data.isMainFrame(), false))
              .onPageBegin((event) => {
                if (event) FeedbackWebView.pageStarted(event.url)
              })
              .onPageEnd((event) => {
                if (event) FeedbackWebView.pageFinished(event.url, this.feedbackWeb)
              })
          }
          .width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_background'))
          .padding({ top: 40, bottom: 24 })
          if (this.feedbackPopupUrl.length > 0) {
            Column() {
              Row() {
                Blank()
                Text(this.feedbackSuggest ? $r('app.string.feedback_suggest') : $r('app.string.feedback_title')).fontSize(18)
                Blank()
                Button('×', { type: ButtonType.Circle })
                  .onClick(() => FeedbackWebView.closePopup())
              }.width('100%').padding(12)
              Web({ src: this.feedbackPopupUrl, controller: this.feedbackPopupWeb })
                .width('100%').layoutWeight(1)
                .javaScriptAccess(true).domStorageAccess(true).fileAccess(false)
                .onLoadIntercept((event) => event !== undefined && FeedbackWebView.intercept(
                  event.data.getRequestUrl(), event.data.isMainFrame(), true))
            }
            .width('100%').height('100%').backgroundColor($r('sys.color.ohos_id_color_background'))
            .padding({ top: 40, bottom: 24 })
          }
        }
        .width('100%').height('100%')
      }
    }
    .height('100%').width('100%')
    .onMouse((event: MouseEvent) => SessionInput.current?.mouse(event))
    .onAxisEvent((event: AxisEvent) => SessionInput.current?.wheel(event))
    .onKeyPreIme((event: KeyEvent) => SessionInput.current?.key(event) ?? false)
    .onFocusAxisEvent((event: FocusAxisEvent) => SessionInput.current?.motion(event))
  }

  onBackPress(): boolean {
    if (this.challenge.length > 0) {
      Verification.close(false)
      return true
    }
    if (this.agreementUrl.length > 0) {
      AgreementWebView.close()
      return true
    }
    if (this.feedbackPopupUrl.length > 0) {
      FeedbackWebView.closePopup()
      return true
    }
    if (this.feedbackUrl.length > 0) {
      FeedbackWebView.close()
      return true
    }
    this.context.eventHub.emit(EVENT_BACK_PRESS)
    return true
  }
}
