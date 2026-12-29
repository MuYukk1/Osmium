import { util } from '@kit.ArkTS'
import { deviceInfo } from '@kit.BasicServicesKit'
import { huks } from '@kit.UniversalKeystoreKit'
import { userAuth } from '@kit.UserAuthenticationKit'
import { Any, MethodCall } from '@ohos/flutter_ohos'
import { values } from './Channels'

function signProperties(): huks.HuksParam[] {
  return [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_ECC },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_ECC_KEY_SIZE_256 },
    { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_SIGN },
    { tag: huks.HuksTag.HUKS_TAG_DIGEST, value: huks.HuksKeyDigest.HUKS_DIGEST_SHA256 }
  ]
}

function creationOptions(): huks.HuksOptions {
  const properties = signProperties()
  properties.push({
    tag: huks.HuksTag.HUKS_TAG_USER_AUTH_TYPE,
    value: huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_PIN | huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FACE |
      huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FINGERPRINT
  }, {
    tag: huks.HuksTag.HUKS_TAG_KEY_AUTH_ACCESS_TYPE,
    value: huks.HuksAuthAccessType.HUKS_AUTH_ACCESS_INVALID_CLEAR_PASSWORD
  }, {
    tag: huks.HuksTag.HUKS_TAG_CHALLENGE_TYPE,
    value: huks.HuksChallengeType.HUKS_CHALLENGE_TYPE_NORMAL
  })
  if (deviceInfo.sdkApiVersion >= 26) {
    properties.push({
      tag: huks.HuksTag.HUKS_TAG_KEY_SECURITY_LEVEL,
      value: huks.HuksKeySecurityLevel.HUKS_KEY_SECURITY_LEVEL_TEE
    })
  }
  return { properties: properties }
}

async function authenticate(challenge: Uint8Array, title: string): Promise<Uint8Array> {
  const request: userAuth.AuthParam = {
    challenge: challenge,
    authType: [userAuth.UserAuthType.FACE, userAuth.UserAuthType.FINGERPRINT, userAuth.UserAuthType.PIN],
    authTrustLevel: userAuth.AuthTrustLevel.ATL2
  }
  const instance = userAuth.getUserAuthInstance(request, { title: title })
  try {
    return await new Promise<Uint8Array>((resolve, reject) => {
      const callback: userAuth.IAuthCallback = {
        onResult: (result: userAuth.UserAuthResult) => {
          if (result.result === 0 && result.token && result.token.length > 0) resolve(result.token)
          else reject(new Error('Authentication cancelled'))
        }
      }
      instance.on('result', callback)
      instance.start()
    })
  } finally {
    instance.off('result')
  }
}

export async function deviceKey(call: MethodCall): Promise<Any> {
  const id = call.argument('id') as string
  if (!/^[a-zA-Z0-9_-]{43}$/.test(id)) throw new Error('Invalid id')
  const alias = 'com.osmium.key.v1.' + id
  const empty: huks.HuksOptions = { properties: [] }
  if (call.method === 'deviceKeyRemove') {
    if (await huks.hasKeyItem(alias, empty)) await huks.deleteKeyItem(alias, empty)
    return true
  }
  const input = call.argument('input') as Uint8Array
  const reason = call.argument('reason') as string
  const create = call.method === 'deviceKeyCreate'
  const text = util.TextDecoder.create('utf-8').decodeToString(input)
  if (input.length >= 100 || !text.startsWith('Osmium device key v1\n' + (create ? 'register' : 'login') + '\n') ||
    !/^Osmium device key v1\n(register|login)\n[a-zA-Z0-9_-]{43}$/.test(text)) throw new Error('Invalid challenge')
  if (create) {
    if (await huks.hasKeyItem(alias, empty)) throw new Error('Duplicate key')
    await huks.generateKeyItem(alias, creationOptions())
  }
  try {
    const publicKey = (await huks.exportKeyItem(alias, empty)).outData
    if (!publicKey) throw new Error('Unavailable key')
    const session = await huks.initSession(alias, { properties: signProperties() })
    try {
      if (!session.challenge) throw new Error('Missing challenge')
      const token = await authenticate(session.challenge, reason)
      const options: huks.HuksOptions = { properties: signProperties(), inData: input }
      const signature = (await huks.finishSession(session.handle, options, token)).outData
      if (!signature) throw new Error('Missing signature')
      return values({ 'signature': signature, 'publicKey': publicKey })
    } catch (_) {
      await huks.abortSession(session.handle, empty).catch(() => {})
      throw new Error('Signing failed')
    }
  } catch (_) {
    if (create) await huks.deleteKeyItem(alias, empty).catch(() => {})
    throw new Error('Key unavailable')
  }
}
