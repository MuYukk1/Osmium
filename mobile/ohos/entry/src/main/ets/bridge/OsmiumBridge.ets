import { Any, FlutterEngine, MethodCall } from '@ohos/flutter_ohos'
import { abilityAccessCtrl, bundleManager, common, Permissions } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { deviceInfo, BusinessError } from '@kit.BasicServicesKit'
import { scanBarcode, scanCore } from '@kit.ScanKit'
import { SessionInput } from './SessionInput'
import { NetworkObserver } from './NetworkObserver'
import { RemotePlayback } from './RemotePlayback'
import { Calls, Events, values } from './Channels'
import { PrivateStore } from './PrivateStore'
import { VideoSurface } from './VideoSurface'
import { MobileFiles } from './Files'
import { Verification } from './Verification'
import { AgreementWebView } from './AgreementWebView'
import { FeedbackWebView } from './FeedbackWebView'
import { deviceKey } from './DeviceKey'
import { SessionClipboard } from './SessionClipboard'

export class OsmiumBridge {
  private calls: Calls[] = []
  private surface: VideoSurface
  private files: MobileFiles
  private clipboard: SessionClipboard
  private store: PrivateStore
  private input: Events
  private controls: SessionInput
  private links: Events
  private network: NetworkObserver
  private playback: RemotePlayback
  private initialLink?: string

  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext, engine: FlutterEngine) {
    this.context = context
    const bus = engine.getDartExecutor().getBinaryMessenger()
    this.surface = new VideoSurface(engine.getFlutterRenderer())
    this.files = new MobileFiles(context)
    this.clipboard = new SessionClipboard(() => this.permission('ohos.permission.READ_PASTEBOARD'))
    this.store = new PrivateStore(context.filesDir)
    this.input = new Events(bus, 'com.osmium.mobile/input_events', () => this.controls.start(),
      () => this.controls.close())
    this.controls = new SessionInput(this.input)
    this.links = new Events(bus, 'com.osmium.mobile/deep_links')
    this.network = new NetworkObserver(bus)
    this.playback = new RemotePlayback(context, this.input)
    this.calls = [
      new Calls(bus, 'plugins.flutter.io/path_provider', (call: MethodCall) => this.files.directory(call)),
      new Calls(bus, 'plugins.flutter.io/shared_preferences', (call: MethodCall) => this.store.call(call, false)),
      new Calls(bus, 'plugins.it_nomads.com/flutter_secure_storage', (call: MethodCall) => this.store.call(call, true)),
      new Calls(bus, 'com.osmium.mobile/native', (call: MethodCall) => this.nativeCall(call))
    ]
  }

  private async permission(name: Permissions): Promise<boolean> {
    const manager = abilityAccessCtrl.createAtManager()
    if (manager.checkAccessTokenSync(this.context.applicationInfo.accessTokenId, name) === 0) return true
    const result = await manager.requestPermissionsFromUser(this.context, [name])
    return result.authResults[0] === 0
  }

  onLink(link?: string): void {
    if (!link || link.length > 4096 || !/^osmium:\/\/(qr-login|oauth-done)(?:[/?#]|$)/i.test(link)) return
    if (this.links.listening) this.links.send(link)
    else this.initialLink = link
  }

  backgroundChanged(value: boolean): void {
    if (value) this.controls.reset()
    else this.clipboard.clearPending().catch(() => {})
    this.playback.backgroundChanged(value)
  }

  private async nativeCall(call: MethodCall): Promise<Any> {
    switch (call.method) {
      case 'getAppVersionCode':
      case 'getAppBuildInfo': {
        const info = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
        return call.method === 'getAppVersionCode' ? info.versionCode : values({ 'version': info.versionName })
      }
      case 'getDisplayMetrics':
      case 'getDisplayPixelSize': return VideoSurface.metrics()
      case 'getDeviceBrandModel': return deviceInfo.brand + ' ' + deviceInfo.productModel
      case 'getInitialDeepLink': {
        const link = this.initialLink
        this.initialLink = undefined
        return link ?? null
      }
      case 'keepAwake': {
        const main = await window.getLastWindow(this.context)
        await main.setWindowKeepScreenOn(call.argument('enabled') as boolean)
        return null
      }
      case 'setImmersiveMode': {
        const main = await window.getLastWindow(this.context)
        const enabled = call.argument('enabled') as boolean
        await main.setWindowLayoutFullScreen(true)
        await main.setWindowSystemBarEnable(enabled ? [] : ['status', 'navigation'])
        return null
      }
      case 'setOrientationLock': {
        const main = await window.getLastWindow(this.context)
        const mode = call.argument('mode') as number
        const orientation = mode === 2 ? window.Orientation.AUTO_ROTATION_LANDSCAPE :
          mode === 1 ? window.Orientation.PORTRAIT : window.Orientation.UNSPECIFIED
        await main.setPreferredOrientation(orientation)
        return null
      }
      case 'postMessageNotification': return this.playback.notify(call)
      case 'dismissMessageNotification': return this.playback.dismiss(call.argument('id') as number)
      case 'setConnectionPresence': {
        const enabled = call.argument('enabled') as boolean
        if (!enabled || !call.argument('sessionActive')) this.playback.close()
        return enabled
      }
      case 'setRemotePlayback':
        await this.playback.setSession(call.argument('sessionId') as string, call.argument('active') as boolean)
        return null
      case 'setPointerCapture': return this.controls.capture(call.argument('enabled') as boolean)
      case 'setGamepadRumble':
        this.controls.rumble(call.argument('left') as number, call.argument('right') as number)
        return null
      case 'setVideoFrameRate':
        this.surface.setFrameRate(call.argument('textureId') as number, call.argument('fps') as number)
        return null
      case 'clipboardSourceConnected': this.clipboard.connect(call.argument('sourceUuid') as Uint8Array); return null
      case 'createSurface': return this.surface.create(call)
      case 'resizeSurface': this.surface.resize(call); return null
      case 'rebindSurface': return this.surface.rebind()
      case 'destroySurface': this.surface.close(call.argument('textureId') as number); return null
      case 'requestMicrophone': return this.permission('ohos.permission.MICROPHONE')
      case 'clipboardRevision': return this.clipboard.revision()
      case 'readLocalClipboardContent': return this.clipboard.read(call.argument('maxBytes') as number)
      case 'writeRemoteClipboardContent': return this.clipboard.write(call)
      case 'cancelPendingClipboardWrite': this.clipboard.cancel(); return null
      case 'clearSessionClipboard':
        await this.clipboard.clear(call.argument('sourceUuid') as Uint8Array)
        return null
      case 'deviceKeyCreate':
      case 'deviceKeySign':
      case 'deviceKeyRemove': return deviceKey(call)
      case 'pickFiles': return this.files.pick(call)
      case 'saveFile': return this.files.save(call.argument('name') as string, call.argument('bytes') as Uint8Array)
      case 'exportFile': return this.files.exportFile(call.argument('path') as string)
      case 'shareSessionDebugLog': return this.files.exportLog(call.argument('name') as string)
      case 'compressAvatar': return this.files.avatar(call.argument('bytes') as Uint8Array)
      case 'verify': return Verification.show(call.argument('url') as string)
      case 'dismissVerification': Verification.close(false); return null
      case 'openAgreementWebView': return AgreementWebView.open(call.argument('url') as string,
        call.argument('title') as string)
      case 'openFeedbackWebView': return FeedbackWebView.open(call.argument('ticket') as string,
        call.argument('target') as string, call.argument('payload') as Uint8Array)
      case 'closeFeedbackWebView': FeedbackWebView.close(); return null
      case 'scanQr': {
        const options: scanBarcode.ScanOptions = {
          scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: true
        }
        try {
          const scanned = await scanBarcode.startScanForResult(this.context, options)
          return scanned.originalValue
        } catch (e) {
          if ((e as BusinessError).code === 1000500002) return null
          throw new Error('Scan unavailable')
        }
      }
      case 'openExternalUrl': {
        const url = call.argument('url') as string
        if (!/^https?:\/\//i.test(url)) return false
        await this.context.startAbility({ action: 'ohos.want.action.viewData', uri: url })
        return true
      }
      default: throw new Error('Unsupported method')
    }
  }

  close(): void {
    Verification.close(false)
    AgreementWebView.close()
    FeedbackWebView.close()
    this.clipboard.cancel()
    this.surface.close()
    this.calls.forEach((channel: Calls) => channel.close())
    this.playback.close()
    this.input.close()
    this.network.close()
    this.links.close()
  }
}
