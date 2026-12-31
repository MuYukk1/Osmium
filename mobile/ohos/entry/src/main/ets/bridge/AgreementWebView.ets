import { url } from '@kit.ArkTS'

export class AgreementWebView {
  private static pending?: (opened: boolean) => void

  static open(address: string, title: string): Promise<boolean> {
    const target = url.URL.parseURL(address)
    if ((target.protocol !== 'https:' && target.protocol !== 'http:') ||
      !target.hostname || target.username || target.password ||
      !/\/api\/legal\/(terms|privacy|cross-border|recipients)$/.test(target.pathname)) {
      return Promise.resolve(false)
    }
    AgreementWebView.close()
    return new Promise<boolean>((resolve) => {
      AgreementWebView.pending = resolve
      AppStorage.setOrCreate('osmiumAgreementTitle', title)
      AppStorage.setOrCreate('osmiumAgreementUrl', target.href)
    })
  }

  static close(): void {
    const callback = AgreementWebView.pending
    AgreementWebView.pending = undefined
    AppStorage.setOrCreate('osmiumAgreementUrl', '')
    AppStorage.setOrCreate('osmiumAgreementTitle', '')
    callback?.(true)
  }
}
