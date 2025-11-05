import fetch from "node-fetch";
import hbs from "handlebars";
import fs from "fs/promises";
import path from "path";
import { execFile } from "child_process";
import { promisify } from "util";
const execFileAsync = promisify(execFile);

async function toEnglish(str, fromLang) {
  if (!str || fromLang === "en" || fromLang === "EN") return str;
  try {
    const res = await fetch("http://127.0.0.1:18900/translate", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ text: str, source_lang: fromLang, target_lang: "en" }),
      timeout: 5000
    });
    if (res.ok) {
      const data = await res.json();
      if (data.error) {
        // Translator error (model missing, etc.)
        return "[translation_pending] " + str;
      }
      return data.text || str;
    }
  } catch(e) {}
  return "[translation_pending] " + str;
}

async function deepTranslate(obj, lang) {
  if (typeof obj === "string") return await toEnglish(obj, lang);
  if (Array.isArray(obj)) return await Promise.all(obj.map(item => deepTranslate(item, lang)));
  if (obj && typeof obj === "object") {
    const result = {};
    for (const key in obj) {
      result[key] = await deepTranslate(obj[key], lang);
    }
    return result;
  }
  return obj;
}

const PROBES = {
  en: [
    "How was your day today?",
    "What activities did you enjoy?",
    "Did you have any concerns?"
  ],
  fr: [
    "Comment s'est passée votre journée?",
    "Quelles activités avez-vous appréciées?",
    "Avez-vous eu des inquiétudes?"
  ],
  es: [
    "¿Cómo estuvo su día?",
    "¿Qué actividades disfrutó?",
    "¿Tuvo alguna preocupación?"
  ],
  fil: [
    "Kimusta ang iyong araw?",
    "Anong mga gawain ang nagustuhan niyo?",
    "May mga alalahanin ba kayo?"
  ],
  hi: [
    "आज आपका दिन कैसा था?",
    "आपने कौन सी गतिविधियां पसंद आईं?",
    "क्या चिंताएं थीं उठनी मां?"
  ],
  bo: [
    "ཡངས་ངན་དེས་འདི་བྱུང་པ་ལེགས།",
    "ཁྱེད་ཀྱིས་བྱས་པ་ཚེ་ཚེ། མགྱོགས་མི།",
    "ཐུབ་པ་གང་ཡང་ཡིན་ངེས།"
  ]
};

export function mountFinalizeAndProbes(app) {
  app.post("/convo/probe", async (req, res) => {
    try {
      const { slotName, lang = "en" } = req.body;
      const probes = PROBES[lang.toLowerCase()] || PROBES.en;
      const probe = probes[Math.floor(Math.random() * probes.length)];
      res.json({ probe, lang });
    } catch(e) {
      res.status(400).json({ error: e.message });
    }
  });

  app.post("/report/finalize", async (req, res) => {
    try {
      const reportData = req.body;
      const lang = reportData.lang || reportData.language || "en";

      // Deep translate all strings to English
      const translatedData = await deepTranslate(reportData, lang);
      
      // Create directory
      const reportsRoot = process.env.REPORTS_DIR || "/Volumes/AINAS/PROJECTS/CCRS/PSW-REPORTS";
      const dateStr = new Date().toISOString().split("T")[0];
      const sessionId = translatedData.sessionId || `session_${Date.now()}`;
      const outDir = path.join(reportsRoot, dateStr, sessionId);
      await fs.mkdir(outDir, { recursive: true });
      
      // Write JSON
      const jsonPath = path.join(outDir, "report.json");
      await fs.writeFile(jsonPath, JSON.stringify(translatedData, null, 2));
      
      // Write markdown
      const mdTemplate = await fs.readFile("/Volumes/AI/AI Services/reporting/templates/report.md", "utf8");
      const mdRenderer = hbs.compile(mdTemplate);
      const mdContent = mdRenderer(translatedData);
      await fs.writeFile(path.join(outDir, "report.md"), mdContent);
      
      // Write HTML
      const htmlTemplate = await fs.readFile("/Volumes/AI/AI Services/reporting/templates/report.html", "utf8");
      const htmlRenderer = hbs.compile(htmlTemplate);
      const htmlContent = htmlRenderer(translatedData);
      const htmlPath = path.join(outDir, "report.html");
      await fs.writeFile(htmlPath, htmlContent);
      
      // Generate PDF
      const pdfPath = path.join(outDir, "report.pdf");
      await execFileAsync(process.execPath, ["/Volumes/AI/AI Services/reporting/bin/render_pdf.js", htmlPath, pdfPath]);
      
      res.json({ 
        success: true, 
        artifacts: { json: jsonPath, md: path.join(outDir, "report.md"), html: htmlPath, pdf: pdfPath } 
      });
    } catch(e) {
      res.status(500).json({ error: e.message });
    }
  });
}
