
import sys, json
sys.path.insert(0, r"C:\Users\brianlee\AI\wuxia-q-main\tools")
from sess import Sess
z = int(sys.argv[1]) if len(sys.argv) > 1 else 8
s = Sess()
s.call(1121, json.dumps({"platform":"android","zone":z,"id":"10001","isGuest":False,"deviceId":"e910bd8e74697ff2"}, ensure_ascii=False))
o = json.loads(s.call(136, '{"top10":true}'))
s.close()
rows = (o.get("top10") or []) + (o.get("rivals") or [])
print("rows:", len(rows))
for r in rows[:8]:
    f = r.get("formation") or {}
    print("  %-6s %-14s lv%-4s totalValue=%-10s formation=%s/lv%s slots=%s" % (
        r.get("id"), r.get("name"), r.get("level"), r.get("totalValue"),
        f.get("tid"), f.get("level"), r.get("slots")))
