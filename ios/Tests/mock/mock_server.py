"""Local mock of the links backend (run this file) = v2 (Google sign-in, links, prompts) + Projects (projects-api-contract.md).

Projects: CRUD, memberships (add / remove / replace), POST /api/links project_ids (additive merge, also for
duplicates), all-or-nothing 404 for unknown ids, 409 duplicate names, on-demand summary per profile language
(400 when nothing is analysed, 200 + status "error" when the project name contains "fail"), summary_outdated
from a fingerprint of the inputs.
"""
import sys
import time

import mock_server_v2 as base
from mock_server_v2 import USERS, LIBRARIES, ts, is_youtube, make_link as _make_link

PROJECTS = {u["id"]: [] for u in USERS.values()}   # user id -> [project dict (internal)]
NEXT_PROJECT_ID = [10]


def make_link(*args, **kwargs):
    link = _make_link(*args, **kwargs)
    link["project_ids"] = []
    return link


base.make_link = make_link
for library in LIBRARIES.values():
    for link in library:
        link["project_ids"] = []

SUMMARY_TEXT = {
    "en": "## What these videos have in common\n\n"
          "All the videos explain how **modern AI models** learn from data and produce answers.\n\n"
          "## Key ideas\n\n"
          "- Models learn patterns from huge amounts of text, then predict the **next token**.\n"
          "- Fine-tuning and good prompts matter as much as model size.\n"
          "- Always check important facts.\n\n"
          "## Conclusion\n\nStart with the introduction video, then go deeper with the visual explanations.",
    "fr": "## Ce que ces vidéos ont en commun\n\n"
          "Toutes les vidéos expliquent comment les **modèles d’IA modernes** apprennent à partir de données "
          "et produisent des réponses.\n\n"
          "## Idées clés\n\n"
          "- Les modèles apprennent des régularités dans d’énormes quantités de texte, puis prédisent le **token suivant**.\n"
          "- L’ajustement fin et les bons prompts comptent autant que la taille du modèle.\n"
          "- Vérifiez toujours les faits importants.\n\n"
          "## Conclusion\n\nCommencez par la vidéo d’introduction, puis approfondissez avec les explications visuelles.",
}


def members(user, project):
    return [l for l in LIBRARIES[user["id"]] if project["id"] in l["project_ids"]]


def analysed(user, project):
    return [l for l in members(user, project) if l.get("analysis")]


def fingerprint(user, project):
    return sorted((l["id"], (l.get("analysis") or {}).get("generated_at") or "") for l in members(user, project))


def project_out(user, project):
    lang = user["language"]
    state = project["summaries"].get(lang)
    summary = state["summary"] if state else None
    return {
        "id": project["id"], "name": project["name"], "created_at": project["created_at"],
        "updated_at": project["updated_at"],
        "link_count": len(members(user, project)), "analysed_link_count": len(analysed(user, project)),
        "summary_status": state["status"] if state else "none",
        "summary_error": state["error"] if state else None,
        "summary_outdated": bool(summary) and state["fingerprint"] != fingerprint(user, project),
        "summary": summary,
    }


def ids(values):
    out = []
    for v in values or []:
        try:
            v = int(v)
        except (TypeError, ValueError):
            return None
        if v not in out:
            out.append(v)
    return out


class Handler(base.Handler):
    def _route(self, method):
        parts = self.path.split("?")[0].strip("/").split("/")
        if parts[:2] != ["api", "projects"] and not (
                parts[:2] == ["api", "links"] and (method == "POST" and len(parts) == 2 or parts[3:] == ["projects"])):
            return super()._route(method)
        user = self._user()
        if user is None:
            return self._send(401, {"detail": "Not authenticated"})
        library = LIBRARIES[user["id"]]
        projects = PROJECTS[user["id"]]
        find_project = lambda pid: next((p for p in projects if p["id"] == pid), None)

        def valid_name(name, exclude=None):
            name = (name or "").strip()
            if not 1 <= len(name) <= 100:
                self._send(422, {"detail": [{"msg": "Name must be 1 to 100 characters"}]})
                return None
            if any(p["name"].lower() == name.lower() and p is not exclude for p in projects):
                self._send(409, {"detail": "You already have a project with this name"})
                return None
            return name

        # POST /api/links with optional project_ids (additive, all-or-nothing)
        if parts == ["api", "links"]:
            body = self._body()
            pids = ids(body.get("project_ids"))
            if pids is None or any(find_project(p) is None for p in pids):
                return self._send(404, {"detail": "Project not found"})
            url = body.get("url", "")
            if not url.startswith("http"):
                return self._send(422, {"detail": [{"msg": "Input should be a valid URL"}]})
            existing = next((l for l in library if l["url"] == url), None)
            if existing:
                existing["project_ids"] = sorted(set(existing["project_ids"]) | set(pids))
                return self._send(200, existing)
            lang = user["language"]
            title = body.get("title") or ("How Large Language Models Work" if is_youtube(url) else None)
            if not is_youtube(url):
                link = make_link(url, title, lang, "none")
            elif "fail" in url:
                time.sleep(2)
                link = make_link(url, title, lang, "error",
                                 error="No transcript available for this video (captions are disabled).")
            else:
                time.sleep(10 if "slow" in url else 2)
                link = make_link(url, title, lang, "done")
            link["project_ids"] = sorted(pids)
            library.insert(0, link)
            return self._send(201, link)

        # PUT /api/links/{id}/projects (replace) and POST (add, keeps the others). Both all-or-nothing.
        if parts[:2] == ["api", "links"]:
            link = next((l for l in library if str(l["id"]) == parts[2]), None)
            if link is None:
                return self._send(404, {"detail": "Link not found"})
            if method not in ("PUT", "POST"):
                return self._send(405, {"detail": "Method not allowed"})
            pids = ids(self._body().get("project_ids"))
            if pids is None or any(find_project(p) is None for p in pids):
                return self._send(404, {"detail": "Project not found"})
            if method == "POST":
                pids = set(pids) | set(link.get("project_ids", []))
            link["project_ids"] = sorted(pids)
            return self._send(200, link)

        if len(parts) == 2:
            if method == "GET":
                return self._send(200, [project_out(user, p) for p in sorted(projects, key=lambda p: p["name"].lower())])
            if method == "POST":
                name = valid_name(self._body().get("name"))
                if name is None:
                    return
                NEXT_PROJECT_ID[0] += 1
                project = {"id": NEXT_PROJECT_ID[0], "name": name, "created_at": ts(), "updated_at": ts(), "summaries": {}}
                projects.append(project)
                return self._send(201, project_out(user, project))

        project = find_project(int(parts[2])) if parts[2].isdigit() else None
        if project is None:
            return self._send(404, {"detail": "Project not found"})
        rest = parts[3:]
        if rest == [] and method == "GET":
            return self._send(200, project_out(user, project))
        if rest == [] and method == "PUT":
            name = valid_name(self._body().get("name"), exclude=project)
            if name is None:
                return
            project.update(name=name, updated_at=ts())
            return self._send(200, project_out(user, project))
        if rest == [] and method == "DELETE":
            projects.remove(project)
            for l in library:
                l["project_ids"] = [p for p in l["project_ids"] if p != project["id"]]
            return self._send(204)
        if rest == ["links"] and method == "GET":
            return self._send(200, members(user, project))
        if rest == ["links"] and method == "POST":
            lids = ids(self._body().get("link_ids"))
            targets = [next((l for l in library if l["id"] == i), None) for i in (lids or [])]
            if lids is None or any(t is None for t in targets):
                return self._send(404, {"detail": "Link not found"})
            for l in targets:
                l["project_ids"] = sorted(set(l["project_ids"]) | {project["id"]})
            return self._send(200, project_out(user, project))
        if len(rest) == 2 and rest[0] == "links" and method == "DELETE":
            link = next((l for l in library if str(l["id"]) == rest[1]), None)
            if link is None:
                return self._send(404, {"detail": "Link not found"})
            link["project_ids"] = [p for p in link["project_ids"] if p != project["id"]]
            return self._send(204)
        if rest == ["summary"] and method == "POST":
            if not analysed(user, project):
                return self._send(400, {"detail": "No video in this project has an analysis yet."})
            time.sleep(3)
            lang = user["language"]
            previous = project["summaries"].get(lang)
            if "fail" in project["name"].lower():
                project["summaries"][lang] = {
                    "status": "error", "error": "Gemini is overloaded right now. Try again in a minute.",
                    "summary": previous["summary"] if previous else None,
                    "fingerprint": previous["fingerprint"] if previous else None}
            else:
                project["summaries"][lang] = {
                    "status": "done", "error": None, "fingerprint": fingerprint(user, project),
                    "summary": {"model": "gemini-3.5-flash-lite", "generated_at": ts(), "language": lang,
                                "content": SUMMARY_TEXT[lang], "link_count": len(analysed(user, project)),
                                "input_truncated": False}}
            return self._send(200, project_out(user, project))
        self._send(404, {"detail": "Not found"})


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    base.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
