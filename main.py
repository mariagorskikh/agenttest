import os
import logging
from flask import Flask, request, jsonify
from crewai import Agent, Task, Crew, Process

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

app = Flask(__name__)


def build_crew(topic: str) -> Crew:
    """Build a research crew for the given topic."""
    tools = []
    try:
        if os.environ.get("SERPER_API_KEY"):
            from crewai_tools import SerperDevTool
            tools = [SerperDevTool()]
            logger.info("SerperDevTool enabled for web search")
    except Exception as e:
        logger.warning(f"Could not load SerperDevTool: {e}")

    researcher = Agent(
        role="Senior Research Analyst",
        goal=f"Research the following topic thoroughly: {topic}",
        backstory=(
            "You are an expert research analyst with decades of experience "
            "gathering and synthesizing information from multiple sources. "
            "You are thorough, accurate, and always cite your reasoning."
        ),
        tools=tools,
        verbose=False,
    )

    writer = Agent(
        role="Content Writer",
        goal="Write a clear, well-structured summary based on the research provided",
        backstory=(
            "You are a skilled writer who excels at turning complex research "
            "into clear, concise, and engaging summaries. You organize information "
            "logically and highlight key takeaways."
        ),
        verbose=False,
    )

    research_task = Task(
        description=(
            f"Conduct thorough research on: {topic}\n\n"
            "Gather key facts, recent developments, and important context. "
            "Provide detailed findings with supporting evidence."
        ),
        expected_output="Detailed research findings with key facts and evidence",
        agent=researcher,
    )

    writing_task = Task(
        description=(
            "Using the research findings provided, write a clear and well-organized summary. "
            "Include an overview, key findings, and a brief conclusion. "
            "Keep it informative but concise (under 500 words)."
        ),
        expected_output="A well-structured summary with overview, key findings, and conclusion",
        agent=writer,
    )

    return Crew(
        agents=[researcher, writer],
        tasks=[research_task, writing_task],
        process=Process.sequential,
        verbose=False,
    )


@app.route("/")
def index():
    return jsonify({
        "name": "CrewAI Research Agent",
        "description": "A research assistant powered by CrewAI with a researcher and writer agent team",
        "endpoints": {
            "POST /chat": "Send a research topic and get a summarized response",
            "GET /health": "Health check",
        },
    })


@app.route("/health")
def health():
    return jsonify({"status": "healthy"})


@app.route("/chat", methods=["POST"])
def chat():
    data = request.get_json(force=True, silent=True) or {}
    message = data.get("message", "").strip()
    if not message:
        return jsonify({"error": "No message provided"}), 400

    if not os.environ.get("OPENAI_API_KEY"):
        return jsonify({"error": "OPENAI_API_KEY not configured"}), 500

    try:
        logger.info(f"Processing research request: {message[:100]}")
        crew = build_crew(message)
        result = crew.kickoff()
        return jsonify({"response": str(result)})
    except Exception as e:
        logger.error(f"Crew execution failed: {e}")
        return jsonify({"error": f"Agent execution failed: {str(e)}"}), 500


if __name__ == "__main__":
    port = int(os.environ.get("PORT", 8080))
    app.run(host="0.0.0.0", port=port)
