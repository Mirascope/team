// Mac-only diagnostic. No microphone, persistent conversation, API key, or audio files.
const {spawn,execFileSync} = require('node:child_process');
const {createInterface} = require('node:readline');
const {mkdtempSync, rmdirSync,readFileSync,unlinkSync} = require('node:fs');
const {tmpdir} = require('node:os');
const {join} = require('node:path');
const live = process.argv.includes('--live');
const rtc = live && require('@roamhq/wrtc');
const cwd = mkdtempSync(join(tmpdir(), 'team-voice-'));
// Generate a fixed test input only. All received audio must come from the remote track.
function fixture() {
  const file = join(cwd, 'input.wav');
  execFileSync('/usr/bin/say', ['-v','Samantha','-o',file,'--data-format=LEI16@48000',
    'Hello. This is a voice test. Please say hello Mirascope.']);
  const wave = readFileSync(file);
  unlinkSync(file);
  const offset = wave.indexOf('data');
  if (offset < 0 || wave.readUInt32LE(offset+4) < 96000) throw Error('No test input available.');
  return wave.subarray(offset+8, offset+8+wave.readUInt32LE(offset+4));
}
const pcm = live && fixture();
const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(OPENAI_|CODEX_API_)/.test(k)));
const cli = spawn('codex', ['app-server'], {cwd, env, stdio: ['pipe', 'pipe', 'ignore']});
let peer, sink, thread, timer, feed, done = false, count = 0;
function send(id, method, params) {
  cli.stdin.write(JSON.stringify({id, method, params}) + '\n');
}
function finish(error) {
  if (done) return;
  done = true;
  clearTimeout(timer); clearInterval(feed);
  if (error) console.error(error.slice(0, 200));
  if (thread && cli.stdin.writable) send(7,'thread/realtime/stop',{threadId:thread});
  cli.stdin.end();
  sink?.stop();
  peer?.close();
  setTimeout(() => {
    cli.kill();
    try { rmdirSync(cwd); } catch {}
    process.exit(error ? 1 : 0);
  }, 750);
}
async function receive({id, method, params, result, error}) {
  if (done) return;
  if (error || method === 'thread/realtime/error') return finish((error || params).message || 'Realtime error');
  if (method && id != null) return finish('Unexpected server request');
  if (method === 'thread/realtime/closed') return finish('Session closed without audio');
  if (id === 1) {
    send(undefined,'initialized',{});
    send(2,'account/read',{refreshToken:false});
  } else if (id === 2) {
    const account = result.account;
    if (account?.type !== 'chatgpt' || account.planType !== 'pro') return finish('Expected a ChatGPT Pro login.');
    send(3,'thread/realtime/listVoices',{});
  } else if (id === 3) {
    console.log('ChatGPT Pro. V3 voice count:',result.voices.v3.length);
    if (!live) return finish();
    send(4,'thread/start',{cwd,ephemeral:true,sandbox:'read-only',approvalPolicy:'never',
      allowProviderModelFallback:false,config:{model_provider:'openai'},
      developerInstructions:'Only return the requested audio. Do not use tools.'});
  } else if (id === 4) {
    thread = result.thread.id;
    peer = new rtc.RTCPeerConnection({iceServers:[],bundlePolicy:'max-bundle'});
    const source = new rtc.nonstandard.RTCAudioSource();
    peer.addTrack(source.createTrack());
    peer.ontrack = ({track}) => {
      sink = new rtc.nonstandard.RTCAudioSink(track);
      sink.ondata = ({samples,sampleRate}) => {
        if (!done && samples.some(s=>Math.abs(s)>250) && ++count >= 15) {
          console.log('Received 15 non-silent audio frames at',sampleRate,'Hz.');
          finish();
        }
      };
    };
    const channel = peer.createDataChannel('oai-events');
    channel.onopen = () => {
      console.log('Media connected. Sending the test utterance.');
      let pos = -48000;
      feed = setInterval(()=>{
        const samples = new Int16Array(480);
        if (pos >= 0 && pos + 960 <= pcm.length) samples.set(new Int16Array(pcm.buffer, pcm.byteOffset+pos, 480));
        source.onData({samples, sampleRate:48000, bitsPerSample:16, channelCount:1, numberOfFrames:480});
        pos += 960;
      },10);
    };
    peer.onconnectionstatechange = () => { if (!done) console.log('WebRTC:',peer.connectionState); };
    await peer.setLocalDescription(await peer.createOffer());
    send(5,'thread/realtime/start',{threadId:thread,version:'v3',outputModality:'audio',
      includeStartupContext:false,transport:{type:'webrtc',sdp:peer.localDescription.sdp},
      prompt:'Voice check. Say Hello Mirascope. Never call tools.'});
  } else if (method === 'thread/realtime/sdp') {
    console.log('Received WebRTC answer.');
    await peer.setRemoteDescription({type:'answer',sdp:params.sdp});
  }
}
cli.on('error',()=>finish('Could not run codex'));
cli.stdin.on('error',()=>finish('Codex input closed'));
cli.on('exit',()=>finish('Codex exited'));
timer=setTimeout(()=>finish('Timed out waiting for voice.'),45000);
createInterface({input:cli.stdout}).on('line',line=>{
  receive(JSON.parse(line)).catch(e=>finish(e.message));
});
send(1,'initialize',{clientInfo:{name:'team_local_probe',title:'Team local probe',version:'0.1'},capabilities:{experimentalApi:true}});
