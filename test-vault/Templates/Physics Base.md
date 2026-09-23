<%*
let title = tp.file.title
if (title.startsWith("Untitled")) {
title = await tp.system.prompt("Title");
await tp.file.rename(`${title}`);
} 
tR += "---"
%>

id: "<%* tR += `${title}` %>"
date_created: "<%tp.file.creation_date("DD:MM:YYYY")%>"
aliases:
- "<%* tR += `${title}` %>"
tags:
  - physics
  - concept
  - todo
---

# <%* tR += `${title}` %>

## See Also

## Reference
***Add reference***
