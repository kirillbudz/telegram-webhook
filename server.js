const express = require("express");
const fetch = (...args) => import("node-fetch").then(({ default: fetch }) => fetch(...args));
const path = require("path");
const fs = require("fs");
const http = require("http");
const https = require("https");
const WebSocket = require("ws");

const app = express();
const HTTP_PORT = 80; // HTTP порт для редиректа на HTTPS
const HTTPS_PORT = 443; // HTTPS для безопасных соединений
const WS_PORT = 8080; // WebSocket порт
const BOT_TOKEN = "7878010731:AAHAbMc2VERUNH6lgZli66ob9MFDS42t75A";
const TELEGRAM_API = `https://api.telegram.org/bot${BOT_TOKEN}/sendMessage`;

// Настройка HTTPS-сервера для WebSocket
const httpsServer = https.createServer({
    cert: fs.readFileSync("/etc/letsencrypt/live/xn----8sbijbyla1a0al.xn--p1ai/fullchain.pem"),
    key: fs.readFileSync("/etc/letsencrypt/live/xn----8sbijbyla1a0al.xn--p1ai/privkey.pem")
}, app); // Передаем app в httpsServer

// Запуск WebSocket сервера через HTTPS
const wss = new WebSocket.Server({ server: httpsServer });

httpsServer.listen(WS_PORT, () => {
    console.log(`✅ WebSocket сервер запущен на порту ${WS_PORT} с HTTPS`);
});

// Обработка WebSocket соединений
wss.on("connection", (ws) => {
    console.log("������ Новое WebSocket соединение");

    ws.on("message", (message) => {
        console.log("������ WebSocket сообщение:", message.toString());
        ws.send(`Вы сказали: ${message}`);
    });

    ws.on("close", () => {
        console.log("❌ WebSocket соединение закрыто");
    });
});

// Настройка Express
app.use(express.json());
app.use(express.static(path.join(__dirname, "public")));

app.get("/", (req, res) => {
    res.sendFile(path.join(__dirname, "public", "index.html"));
});

// Webhook обработчик для Telegram
app.post("/webhook", async (req, res) => {
    console.log("������ Входящий Webhook:", req.body);

    if (req.body.message) {
        const chatId = req.body.message.chat.id;
        const text = req.body.message.text;
        console.log("������ Полученный текст:", text);

        const sendMessageToTelegram = async () => {
            try {
                const response = await fetch(TELEGRAM_API, {
                    method: "POST",
                    headers: { "Content-Type": "application/json" },
                    body: JSON.stringify({
                        chat_id: chatId,
                        text: `✅ Вы сказали: ${text}`
                    })
                });

                const result = await response.json();
                console.log("������ Ответ Telegram API:", result);
            } catch (error) {
                console.error("❌ Ошибка отправки сообщения:", error);
            }
        };

        await sendMessageToTelegram();
    }

    res.sendStatus(200);
});

// Запуск HTTP-сервера для редиректа на HTTPS
http.createServer((req, res) => {
    res.writeHead(301, { "Location": "https://" + req.headers["host"] + req.url });
    res.end();
}).listen(HTTP_PORT, () => {
    console.log(`������ HTTP сервер запущен на http://localhost:${HTTP_PORT} и перенаправляет на HTTPS`);
});

// Запуск HTTPS сервера для Express на 443 порту
httpsServer.listen(HTTPS_PORT, () => {
    console.log(`������ HTTPS сервер запущен на https://xn----8sbijbyla1a0al.xn--p1ai:${HTTPS_PORT}`);
});