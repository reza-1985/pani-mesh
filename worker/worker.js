import { connect } from 'cloudflare:sockets';

const WS_READY_STATE_OPEN = 1;
const WS_READY_STATE_CLOSING = 2;

export default {
    async fetch(request, env, ctx) {
        try {
            const settings = readSettings(env);
            if (!settings) {
                return new Response('Not found', { status: 404 });
            }

            const upgrade = request.headers.get('Upgrade');
            if (upgrade && upgrade.toLowerCase() === 'websocket') {
                return handleWS(request, settings);
            }

            const { pathname } = new URL(request.url);
            if (pathname === `/${settings.id}`) {
                return handleDoH(request);
            }

            return fallback(request, settings);
        } catch (error) {
            console.log('Worker request failed', error);
            return new Response('Internal error', { status: 500 });
        }
    },
};

function readSettings(env) {
    try {
        const data = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(env.ENV), (c) => c.charCodeAt(0))));
        if (!data || data.v !== 1 || typeof data.id !== 'string' || !data.id) return null;
        const pips = (Array.isArray(data.pips) ? data.pips : [])
            .map((s) => String(s).trim())
            .filter(Boolean);

        return {
            id: data.id.toLowerCase(),
            pips,
            fb: String(data.fb || '').trim(),
        };
    } catch {
        return null;
    }
}

async function fallback(request, settings) {
    if (settings.fb) {
        try {
            const target = new URL(settings.fb);
            const url = new URL(request.url);
            url.protocol = target.protocol;
            url.hostname = target.hostname;
            url.port = target.port;
            return fetch(new Request(url, request));
        } catch (error) {
            console.log('Fallback request failed', error);
            // Fall through to the default page.
        }
    }
    return new Response('Not found', { status: 404, headers: { 'Content-Type': 'text/plain' } });
}

function handleDoH(request) {
    const incomming = new URL(request.url);
    const target = new URL('https://security.cloudflare-dns.com/dns-query');
    target.search = incomming.search;
    const req = new Request(target, request);

    return fetch(req);
}

async function handleWS(request, settings) {
    const webSocketPair = new WebSocketPair();
    const [client, webSocket] = Object.values(webSocketPair);
    webSocket.binaryType = 'arraybuffer';
    webSocket.accept();

    const earlyDataHeader = request.headers.get('sec-websocket-protocol') || '';
    const readableWebSocketStream = makeReadableWebSocketStream(webSocket, earlyDataHeader);

    const remoteSocket = { value: null };

    readableWebSocketStream
        .pipeTo(new WritableStream({
            async write(chunk) {
                if (remoteSocket.retrying) {
                    await remoteSocket.retrying;
                    if (webSocket.readyState !== WS_READY_STATE_OPEN || !remoteSocket.value) {
                        throw new Error('TCP retry failed');
                    }
                }
                if (remoteSocket.value) {
                    const writer = remoteSocket.value.writable.getWriter();
                    try {
                        await writer.write(chunk);
                    } finally {
                        writer.releaseLock();
                    }
                    return;
                }

                const header = parseHeader(chunk, settings.id);
                if (header.hasError) throw new Error(header.message);

                const responseHeader = new Uint8Array([header.version[0], 0]);
                const rawClientData = chunk.slice(header.rawDataIndex);

                await handleTCP(remoteSocket, header.addressRemote, header.portRemote, rawClientData, webSocket, responseHeader, settings);
            },
            close() {
                safeCloseTcpSocket(remoteSocket.value);
            },
        }))
        .catch((error) => {
            console.log('WebSocket relay stream failed', error);
            safeCloseTcpSocket(remoteSocket.value);
            safeCloseWebSocket(webSocket, 1011, 'Relay failed');
        });

    // Browsers drop a WebSocket whose subprotocol (Xray's early data) isn't echoed back.
    const headers = earlyDataHeader ? { 'Sec-WebSocket-Protocol': earlyDataHeader } : undefined;
    return new Response(null, { status: 101, webSocket: client, headers });
}

function parseHeader(buffer, userId) {
    const bytes = new Uint8Array(buffer);
    const len = bytes.length;
    const bad = (message) => ({ hasError: true, message });

    if (len < 18) return bad('truncated header'); // version + uuid + addon length
    if (uuidFromBytes(bytes, 1) !== userId) return bad('invalid user');

    let i = 18 + bytes[17]; // skip addons
    if (len < i + 4) return bad('truncated header'); // command + port + address type
    // TCP only: the client blocks UDP and resolves DNS over DoH through TCP.
    if (bytes[i] !== 1) return bad(`command ${bytes[i]} is not supported`);

    const portRemote = (bytes[i + 1] << 8) | bytes[i + 2];
    const addressType = bytes[i + 3];
    i += 4;

    let addressLength;
    switch (addressType) {
        case 1: addressLength = 4; break;
        case 2:
            if (len < i + 1) return bad('truncated header');
            addressLength = bytes[i++];
            break;
        case 3: addressLength = 16; break;
        default: return bad(`invalid address type ${addressType}`);
    }
    if (!addressLength || len < i + addressLength) return bad('truncated address');

    let addressRemote;
    if (addressType === 1) {
        addressRemote = bytes.subarray(i, i + 4).join('.');
    } else if (addressType === 2) {
        addressRemote = new TextDecoder().decode(bytes.subarray(i, i + addressLength));
    } else {
        const view = new DataView(buffer, i, 16);
        const parts = [];
        for (let k = 0; k < 8; k++) parts.push(view.getUint16(k * 2).toString(16));
        addressRemote = parts.join(':');
    }

    return {
        hasError: false,
        addressRemote,
        portRemote,
        rawDataIndex: i + addressLength,
        version: bytes.slice(0, 1),
    };
}

const byteToHex = Array.from({ length: 256 }, (_, i) => (i + 256).toString(16).slice(1));

function uuidFromBytes(arr, offset) {
    const h = (i) => byteToHex[arr[offset + i]];
    return (
        h(0) + h(1) + h(2) + h(3) + '-' + h(4) + h(5) + '-' + h(6) + h(7) + '-' +
        h(8) + h(9) + '-' + h(10) + h(11) + h(12) + h(13) + h(14) + h(15)
    );
}

const CF_STD = "https://cloudflare-dns.com/dns-query";
const CF_SEC = "https://security.cloudflare-dns.com/dns-query";
const CF_FAM = "https://family.cloudflare-dns.com/dns-query";

const CF_DOH_BY_HOST = new Map([
    // standard
    ["1.1.1.1", CF_STD], ["1.0.0.1", CF_STD],
    ["2606:4700:4700::1111", CF_STD], ["2606:4700:4700::1001", CF_STD],
    ["one.one.one.one", CF_STD], ["cloudflare-dns.com", CF_STD],
    // malware blocking
    ["1.1.1.2", CF_SEC], ["1.0.0.2", CF_SEC],
    ["2606:4700:4700::1112", CF_SEC], ["2606:4700:4700::1002", CF_SEC],
    ["security.cloudflare-dns.com", CF_SEC],
    // malware + adult content
    ["1.1.1.3", CF_FAM], ["1.0.0.3", CF_FAM],
    ["2606:4700:4700::1113", CF_FAM], ["2606:4700:4700::1003", CF_FAM],
    ["family.cloudflare-dns.com", CF_FAM],
]);

function cloudflareDoH(address, port) {
    if (Number(port) !== 53) return null;
    let a = String(address).toLowerCase().replace(/^\[|\]$/g, "");
    if (a.includes(":")) {
        try { a = new URL(`http://[${a}]/`).hostname.slice(1, -1); } catch { return null; } // canonical IPv6
    }
    return CF_DOH_BY_HOST.get(a) ?? null;
}

// DNS-over-TCP framing ([2-byte len][msg]) relayed to a DoH endpoint
function startDoHRelay(remoteSocket, webSocket, responseHeader, dohURL, firstChunk) {
    let pending = new Uint8Array(0);
    let headerSent = false;

    async function resolve(query) {
        try {
            const resp = await fetch(dohURL, {
                method: "POST",
                headers: { "content-type": "application/dns-message" },
                body: query,
                signal: AbortSignal.timeout(5000),
            });
            if (!resp.ok) throw new Error(`DoH status ${resp.status}`);
            const answer = new Uint8Array(await resp.arrayBuffer());
            if (webSocket.readyState !== 1) return;
            // no awaits from here to the flag update, so the header can't be sent twice
            const header = headerSent ? new Uint8Array(0) : new Uint8Array(responseHeader);
            const out = new Uint8Array(header.length + 2 + answer.length);
            out.set(header);
            out[header.length] = (answer.length >> 8) & 0xff;
            out[header.length + 1] = answer.length & 0xff;
            out.set(answer, header.length + 2);
            webSocket.send(out);
            headerSent = true;
        } catch (error) {
            // don't silently switch resolvers: close, and let the client retry
            console.log('DNS relay failed', error);
            safeCloseWebSocket(webSocket, 1011, 'DNS relay failed');
        }
    }

    function feed(chunk) {
        const incoming = new Uint8Array(chunk);
        const buf = new Uint8Array(pending.length + incoming.length);
        buf.set(pending);
        buf.set(incoming, pending.length);
        let index = 0;
        while (buf.length - index >= 2) {
            const len = (buf[index] << 8) | buf[index + 1];
            if (buf.length - index - 2 < len) break; // incomplete frame, wait for more
            if (len > 0) resolve(buf.slice(index + 2, index + 2 + len));
            index += 2 + len;
        }
        pending = buf.slice(index);
    }

    // later chunks from the client are written by the caller into remoteSocket.value.writable
    remoteSocket.value = {
        writable: new WritableStream({ write(chunk) { feed(chunk); } }),
        close() { },
    };
    if (firstChunk && firstChunk.byteLength) feed(firstChunk);
}

async function handleTCP(remoteSocket, addressRemote, portRemote, rawClientData, webSocket, responseHeader, settings) {
    const dohURL = cloudflareDoH(addressRemote, portRemote);
    if (dohURL) {
        startDoHRelay(remoteSocket, webSocket, responseHeader, dohURL, rawClientData);
        return;
    }

    async function connectAndWrite(address, port) {
        if (address.includes(':') && !address.startsWith('[')) address = `[${address}]`;
        const tcpSocket = connect({ hostname: address, port });
        remoteSocket.value = tcpSocket;
        let writer;
        try {
            writer = tcpSocket.writable.getWriter();
            await writer.write(rawClientData);
            return tcpSocket;
        } catch (error) {
            if (remoteSocket.value === tcpSocket) remoteSocket.value = null;
            safeCloseTcpSocket(tcpSocket);
            throw error;
        } finally {
            writer?.releaseLock();
        }
    }

    // Cloudflare-hosted targets refuse direct connections from Workers; retry via a proxy IP.
    async function retryConnection() {
        const randomItem = (arr) => arr[Math.floor(Math.random() * arr.length)];
        try {
            const endpoint = settings.pips.length
                ? randomItem(settings.pips)
                : atob('YnBiLnlvdXNlZi5pc2VnYXJvLmNvbQ==');
            const { host, port } = parseHostPort(endpoint);

            const tcpSocket = await connectAndWrite(host, port);
            void tcpSocket.closed.catch((error) => {
                if (error?.name !== 'TypeError' || error.message !== 'This socket has been closed.') console.log('Retry TCP socket failed', error);
            });
            remoteSocketToWS(tcpSocket, webSocket, responseHeader, null);
        } catch (error) {
            console.log('TCP retry failed', error);
            safeCloseWebSocket(webSocket, 1011, 'Relay failed');
        }
    }

    async function retry() {
        const pending = retryConnection();
        remoteSocket.retrying = pending;
        try {
            await pending;
        } finally {
            remoteSocket.retrying = null;
        }
    }

    try {
        const tcpSocket = await connectAndWrite(addressRemote, portRemote);
        remoteSocketToWS(tcpSocket, webSocket, responseHeader, retry);
    } catch (error) {
        console.log('TCP connection failed', error);
        safeCloseWebSocket(webSocket, 1011, 'Relay failed');
    }
}

async function remoteSocketToWS(remoteSocket, webSocket, responseHeader, retry) {
    let header = responseHeader;
    let hasIncomingData = false;
    let relayError;

    try {
        await remoteSocket.readable.pipeTo(new WritableStream({
            async write(chunk, controller) {
                hasIncomingData = true;
                if (webSocket.readyState !== WS_READY_STATE_OPEN) {
                    controller.error('WebSocket is not open');
                }
                if (header) {
                    webSocket.send(await new Blob([header, chunk]).arrayBuffer());
                    header = null;
                } else {
                    webSocket.send(chunk);
                }
            },
            abort() {
                safeCloseTcpSocket(remoteSocket);
            },
        }));
    } catch (error) {
        relayError = error;
    }

    safeCloseTcpSocket(remoteSocket);

    if (webSocket.readyState !== WS_READY_STATE_OPEN) return;

    if (!hasIncomingData && retry) {
        if (relayError) console.log('TCP relay ended before receiving data; retrying', relayError);
        await retry();
        return;
    }

    if (relayError) {
        console.log('TCP relay failed', relayError);
        safeCloseWebSocket(webSocket, 1011, 'Relay failed');
        return;
    }

    safeCloseWebSocket(webSocket, 1000, 'TCP connection closed');
}

function makeReadableWebSocketStream(webSocket, earlyDataHeader) {
    let cancelled = false;
    return new ReadableStream({
        start(controller) {
            webSocket.addEventListener('message', (event) => {
                if (!cancelled) controller.enqueue(event.data);
            });
            webSocket.addEventListener('close', () => {
                safeCloseWebSocket(webSocket);
                if (!cancelled) controller.close();
            });
            webSocket.addEventListener('error', (err) => controller.error(err));

            const { earlyData, error } = base64ToArrayBuffer(earlyDataHeader);
            if (error) controller.error(error);
            else if (earlyData) controller.enqueue(earlyData);
        },
        cancel() {
            if (cancelled) return;
            cancelled = true;
            safeCloseWebSocket(webSocket);
        },
    });
}

function base64ToArrayBuffer(base64Str) {
    if (!base64Str) return { earlyData: null, error: null };
    try {
        const decoded = atob(base64Str.replace(/-/g, '+').replace(/_/g, '/'));
        return { earlyData: Uint8Array.from(decoded, (c) => c.charCodeAt(0)).buffer, error: null };
    } catch (error) {
        return { earlyData: null, error };
    }
}

function safeCloseTcpSocket(socket) {
    if (!socket) return;
    const reportCloseError = (error) => {
        // The runtime may already have closed the socket during relay cleanup.
        if (error?.name === 'TypeError' && error.message === 'This socket has been closed.') return;
        console.log('TCP socket close failed', error);
    };
    try {
        void Promise.resolve(socket.close()).catch(reportCloseError);
    } catch (error) {
        reportCloseError(error);
    }
}

function safeCloseWebSocket(socket, code = 1000, reason) {
    try {
        if (socket.readyState === WS_READY_STATE_OPEN || socket.readyState === WS_READY_STATE_CLOSING) {
            if (reason === undefined) socket.close(code);
            else socket.close(code, reason);
        }
    } catch { }
}

function parseHostPort(input, defaultPort = 443) {
    const url = new URL(`tcp://${input}`);
    if (!url.hostname) throw new Error(`Invalid host:port: ${input}`);
    return {
        host: url.hostname,
        port: url.port ? Number(url.port) : defaultPort,
    };
}