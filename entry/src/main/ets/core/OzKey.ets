import { huks } from '@kit.UniversalKeystoreKit';

const HDC_KEY_ALIAS: string = 'ohazuku.hdc.identity.v1';
const RSA_KEY_BITS: number = huks.HuksKeySize.HUKS_RSA_KEY_SIZE_3072;

const SIGN_PROPERTIES: huks.HuksParam[] = [
  { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_RSA },
  { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: RSA_KEY_BITS },
  { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_SIGN },
  { tag: huks.HuksTag.HUKS_TAG_DIGEST, value: huks.HuksKeyDigest.HUKS_DIGEST_SHA512 },
  { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_PSS },
  { tag: huks.HuksTag.HUKS_TAG_RSA_PSS_SALT_LEN_TYPE,
    value: huks.HuksRsaPssSaltLenType.HUKS_RSA_PSS_SALT_LEN_DIGEST }
];

let pendingPublicKey: Promise<Uint8Array> | null = null;

async function loadPublicKey(): Promise<Uint8Array> {
  const options: huks.HuksOptions = { properties: [] };
  if (!await huks.isKeyItemExist(HDC_KEY_ALIAS, options)) {
    await huks.generateKeyItem(HDC_KEY_ALIAS, { properties: SIGN_PROPERTIES });
  }
  const result: huks.HuksReturnResult = await huks.exportKeyItem(HDC_KEY_ALIAS, options);
  const publicKey: Uint8Array | undefined = result.outData;
  if (publicKey === undefined || publicKey.length === 0 || publicKey[0] !== 0x30) {
    throw new Error('HUKS did not return an X.509 public key');
  }
  return publicKey;
}

/** Reuse the installation key and serialize its initial creation. */
export async function getHdcPublicKey(): Promise<Uint8Array> {
  if (pendingPublicKey !== null) { return pendingPublicKey; }
  const request: Promise<Uint8Array> = loadPublicKey();
  pendingPublicKey = request;
  try {
    return await request;
  } finally {
    pendingPublicKey = null;
  }
}

export async function signHdcChallenge(data: Uint8Array): Promise<Uint8Array> {
  const options: huks.HuksOptions = { properties: SIGN_PROPERTIES };
  const session: huks.HuksSessionHandle = await huks.initSession(HDC_KEY_ALIAS, options);
  let result: huks.HuksReturnResult;
  try {
    result = await huks.finishSession(session.handle, { properties: SIGN_PROPERTIES, inData: data });
  } catch (err) {
    try { await huks.abortSession(session.handle, options); } catch (abortError) { }
    throw err as Error;
  }
  const signature: Uint8Array | undefined = result.outData;
  if (signature === undefined || signature.length !== RSA_KEY_BITS / 8) {
    throw new Error('HUKS did not return an RSA signature');
  }
  return signature;
}
