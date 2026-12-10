"use strict";

// Calls the public REST endpoint and shows the answer. The answer is written
// with textContent, never innerHTML: whatever the name contains stays text.
document.addEventListener("DOMContentLoaded", () => {
    const form = document.getElementById("hello-form");
    const answer = document.getElementById("answer");

    form.addEventListener("submit", async (event) => {
        event.preventDefault();
        const name = document.getElementById("name").value;
        const url = "/api/public/hello" + (name ? "?name=" + encodeURIComponent(name) : "");

        try {
            const response = await fetch(url, {headers: {Accept: "application/json"}});
            const body = await response.json();
            answer.className = "answer";
            answer.textContent = body.message;
        } catch (error) {
            answer.className = "answer error";
            answer.textContent = "Request failed: " + error.message;
        }
    });
});
