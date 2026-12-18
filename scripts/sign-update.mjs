// Signs a finished, stapled archive using an independent asymmetric update key.
import {readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
const [archive,version,build,output]=process.argv.slice(2);
if(!archive||!/^1\.[0-9]+\.[0-9]+$/.test(version)||!/^\d+$/.test(build)||!output)throw new Error('Expected archive, 1.x version, build, manifest path.');
const keyFile=process.env.ZEPHYR_UPDATE_KEY_FILE;
if(!keyFile)throw new Error('Set ZEPHYR_UPDATE_KEY_FILE to the private update key (JWK JSON). Never commit it.');
const saved=JSON.parse(await readFile(keyFile,'utf8'));
const key=await crypto.subtle.importKey('jwk',saved.privateJwk,{name:'ECDSA',namedCurve:'P-256'},false,['sign']);
const hash=createHash('sha256').update(await readFile(archive)).digest('hex');
const origin=process.env.ZEPHYR_BUILD_VARIANT==='sandbox'?'https://staging.alcanca.com':'https://alcanca.com';
const manifest={version,build,sha256:hash,url:`${origin}/zephyr/releases/${version}-${build}/Zephyr.zip`,updatesMajor:1};
const message=`zephyr-update-v1\n${version}\n${build}\n${hash}\n${manifest.url}\n1`;
manifest.signature=Buffer.from(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},key,new TextEncoder().encode(message))).toString('base64url');
await writeFile(output,JSON.stringify(manifest,null,2)+'\n');
console.log('Signed update manifest prepared; nothing published.');
