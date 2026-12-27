# Codaset vocabulary

- **Organisation**: the access boundary. A personal organisation is a tenant too. A project
  groups work inside it. A card can have no project, but always has an organisation.
- **Admin**: a member who runs an organisation, and so every project in it. A **project admin**
  runs one project, and need not be an admin of the organisation.
- **Card**: a unit of work of any size. **Parent** and **child** describe how two cards relate,
  not different types of card. A card can have at most one parent. A child cannot have children.
  A parent and child can belong to different projects but must share an **organisation**.
- **Card number**: a project's **code** and the card's place in it, such as CODA-12. A card in no
  project has none. An old number still finds its card after the card or the code changes.
- **Dependency**: a relationship between two cards that specifies which should come first.
  The first card is a **blocker** for the second while it remains open.
- **Related to**: a two-way link between cards that gives context without implying a hierarchy
  or dependency.
- **Workflow**: a team's process. **Status** is a card's position in it. A **stage** groups
  statuses. A **category** gives a status meaning across workflows, regardless of its name.
- **Board position**: order among cards at one status. A **transition** changes status.
  A **relocation** changes project or workflow and may leave the status alone.
- **Final** describes a Done status. **Closed** describes a card with an **outcome** (why
  it closed). A finished card can still be open.
- **Linked copy**: locally owned workflow offered updates from a source. A duplicate is
  independent from the outset. Detaching ends the link.
- **Signal**: notice that a stream changed. **Fragment**: the viewer's replacement HTML.
  An edit marker is advisory. Database row locks, in contrast, serialize writes.
