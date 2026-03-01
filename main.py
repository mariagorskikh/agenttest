import os
import json
import datetime
from flask import Flask, request, jsonify

app = Flask(__name__)

@app.route("/")
def index():
    return jsonify({
        "agent": "maritime-test-agent",
        "status": "running",
        "version": "1.0.0",
    })

@app.route("/health")
def health():
    return jsonify({"status": "healthy", "uptime": "ok"})

@app.route("/chat", methods=["POST"])
def chat():
    data = request.get_json(silent=True) or {}
    message = data.get("message", "")
    return jsonify({
        "response": f"Echo from test agent: {message}",
        "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    })

@app.route("/webhook", methods=["POST"])
def webhook():
    data = request.get_json(silent=True) or {}
    print(f"[webhook] Received: {json.dumps(data)}")
    return jsonify({"received": True, "echo": data})

if __name__ == "__main__":
    port = int(os.environ.get("PORT", 8080))
    print(f"Test agent starting on port {port}")
    app.run(host="0.0.0.0", port=port)
