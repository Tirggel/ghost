---
name: Ghost Minimalist Noir (The Monolith)
version: 1.4.0
colors:
  primary: "#ffffff"
  on_primary: "#09090b"
  background: "#09090b"
  on_background: "#fafafa"
  surface: "#18181b"
  surface_light: "#27272a"
  border: "#27272a"
  text_main: "#fafafa"
  text_dim: "#a1a1aa"
  error: "#ff5252"
  success: "#4caf50"
  warning: "#ff9800"
  # Kanban Priorities
  priority_urgent: "#ef4444"
  priority_high: "#f97316"
typography:
  fontFamily: Inter
  display:
    fontSize: 24px
    fontWeight: 700
    letterSpacing: "-0.02em"
  heading:
    fontSize: 20px
    fontWeight: 600
  lead:
    fontSize: 18px
    fontWeight: 600
  title:
    fontSize: 15px
    fontWeight: 600
  subhead:
    fontSize: 13.5px
    fontWeight: 600
  body:
    fontSize: 13px
    lineHeight: 1.5
  small:
    fontSize: 12px
  caption:
    fontSize: 11.5px
  sidebar_label:
    fontSize: 12px
  label_tiny:
    fontSize: 10.5px
    fontWeight: 600
    letterSpacing: "0.04em"
rounded:
  none: 0px
  sm: 4px
  default: 6px
  lg: 8px
spacing:
  tiny: 4px
  small: 8px
  medium: 14px
  large: 20px
  extra_large: 28px
  # Standard Settings Spacing
  settings_section: 24px
  settings_header: 8px
  settings_content: 14px
  settings_element: 12px
icons:
  size:
    tiny: 14px
    small: 16px
    medium: 18px
    large: 22px
    extra_large: 26px
    settings: 16px
  colors:
    primary: "{colors.primary}"
    dim: "{colors.text_dim}"
    error: "{colors.error}"
    success: "{colors.success}"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on_primary}"
    height: 34px
    rounded: "{rounded.none}"
    fontSize: 12px
    fontWeight: 600
  button-secondary:
    backgroundColor: "{colors.surface}"
    border: "1px solid {colors.border}"
    textColor: "{colors.text_main}"
    height: 34px
    rounded: "{rounded.none}"
    fontSize: 12px
    fontWeight: 500
  input-field:
    backgroundColor: "{colors.background}"
    border: "1px solid {colors.border}"
    height: 36px
    rounded: "{rounded.none}"
    focusedBorder: "1px solid {colors.primary}"
  selectable-card:
    backgroundColor: "{colors.surface}"
    hoverBackgroundColor: "{colors.surface_light}"
    activeBorderColor: "{colors.primary}"
    padding: 12px
  switch:
    activeTrackColor: "rgba(255, 255, 255, 0.5)"
    activeThumbColor: "{colors.primary}"
    inactiveTrackColor: "{colors.surface_light}"
    inactiveThumbColor: "{colors.text_dim}"
---

# Design System Document: The Monolith

## 1. Creative North Star: "The Monolith"
This design system is built upon the concept of **The Monolith**—an experience that feels carved from a single block of obsidian. It rejects the "web-page" aesthetic in favor of a high-precision, technical instrument. By leaning into a monochromatic, high-contrast grayscale palette, we create an environment where content and AI intelligence are the only focal points.

To move beyond a "generic dark mode," this system utilizes **Tonal Architecture**. Instead of relying on lines to define space, we use weight, light, and mathematical spacing. The result is an interface that feels quiet, authoritative, and impossibly sharp.

---

## 2. Color & Surface Architecture
The palette is strictly monochromatic (Zinc scale). High contrast is achieved through the interaction of `surface` and `background` tokens.

### The "No-Line" Rule
Layout sectioning should primarily be achieved through:
1.  **Tonal Shifting:** Placing a `surface` (#18181b) section against a `background` (#09090b) floor.
2.  **Negative Space:** Using the mathematical spacing tokens to create mental boundaries.

### Surface Hierarchy & Nesting
*   **Base Layer:** `background` (#09090b)
*   **Primary Work Area:** `surface` (#18181b)
*   **Active/Hover State:** `surface_light` (#27272a)
*   **Text (Main):** `text_main` (#fafafa)
*   **Text (Dim):** `text_dim` (#a1a1aa)

---

## 3. Typography: The Inter Technical Scale (Sidebar-Anchored)
We use **Inter** exclusively, anchored to the `12px` sidebar control baseline with calm Title/Sentence Case and restrained weights (`w400`–`w700`):

*   **Display:** 24px, Bold (`w700`). Wizard headers.
*   **Heading:** 20px, SemiBold (`w600`). App header titles.
*   **Title:** 15px, SemiBold (`w600`). Section & toolbar headers (Title Case).
*   **Subhead:** 13.5px, SemiBold (`w600`). Card & dialog sub-headers.
*   **Body:** 13px. Workhorse for messages, titles, and inputs. Line height 1.5.
*   **Sidebar / Controls / Small:** 12px. Sidebar items, sub-tabs, `34px` buttons, secondary descriptions.
*   **Caption / Label Tiny:** 11.5px / 10.5px (`w500`–`w600`). Metadata, badges, form labels, timestamps.

---

## 4. Kanban & Task Management
The Kanban system extends The Monolith with functional color coding for priorities.

### Task Cards
*   **Structure:** Sharp-edged cards (`surface`) with a 3px left border indicating priority.
*   **Priority Colors:**
    *   `Urgent`: #ef4444
    *   `High`: #f97316
    *   `Normal`: `text_dim`
    *   `Low`: `border`
*   **Badges:** Small, technical labels with 8% primary opacity and 2px radius.
*   **Agents:** Agent assignments use an icon (`smart_toy`) and 10% primary opacity background.

### Interaction
*   **Drag & Drop:** Feedback state uses `surface_light` and a subtle 40% black shadow.
*   **Progress:** Completion indicated by primary color text and checkmark (e.g., `3/3 ✓`).
*   **Phase 3: Task Orchestration:**
    - **Dependency Management:** Tasks support `dependsOnIds` to model prerequisites.
    - **Automated Transitions:** The `TaskOrchestrator` background engine monitors task status. When all prerequisites for a "Backlog" task are marked as "Done", it is automatically promoted to "To Do".
    - **Autonomous Loops:** Agents can autonomously create, update, and manage tasks through the Kanban toolset, enabling multi-turn autonomous project execution.

---

## 5. Components

### Buttons & Actions
*   **AppSaveButton:** Primary action (White). Supports a 18px `CircularProgressIndicator` (Black) for loading states.
*   **AppActionButton:** Dual-mode (Primary/Secondary). Sharp corners (`none`).
*   **AppNavButton:** Standardized navigation (Back/Next) in sub-nav bars.

### Input & Selection
*   **AppUnifiedPicker:** The canonical dropdown/picker. Includes a built-in loading state to avoid layout shifts during data fetching.
*   **AppHoverCard:** The base for all selectable tiles. Shifts to `surface_light` over 150ms.

### Emoji & Iconography
*   **Colorful Emojis:** Emojis must always be rendered in color. System-wide `EmojiPicker` uses `appEmojiPickerConfig` with a `surface` background to match the theme.
*   **Icons:** Technical, line-based icons (Material Outlined style). Standardized at 20px for settings.

### Code & Design Editor Presentation
*   **Code Blocks:** Fenced code uses the `highlight`-based viewer with a tonal header (language badge, copy action) and a `surface_light` body. No line borders; hierarchy comes from tonal nesting.
*   **Design System Editor:** Markdown frontmatter and body are edited in the same monochrome editor surface, keeping tokens, headings and code visually consistent with chat rendering.

![Code block presentation in chat](docs/ui-preview/chat_code_block.png)

![Design system Markdown editor](docs/ui-preview/editor.png)

---

## 6. Navigation & Sidebar
*   **Structure:** Vertical sidebar with high-contrast text and pure-white primary icons.
*   **Ordering:** Chat is positioned as the primary entry point, followed by Projects, Kanban, Swarm Board (only visible while a swarm is running or its view is open), Automations, E-Mail (only visible once a mailbox is configured), and Settings, with Identity anchored at the bottom.
*   **Consistency:** Newer workspace views (`Automations`, `Ontology Explorer`) reuse `AppHoverCard`, `AppSwitch`, `AppActionButton`, `AppSaveButton`, and sharp `0px` rectangular borders (`AppColors.surface` / `AppColors.border`).

---

## 7. Visual Patterns & Feedback
*   **Loading States:** Use a stroke-width 2 `CircularProgressIndicator`. In primary buttons, the indicator is Black; in secondary contexts, it matches the `text_dim` or `primary` color.
*   **Transitions:** Strictly 150ms for tonal shifts. No bouncy animations; the feeling should be industrial and rigid.
*   **Asymmetry:** Use asymmetric layouts in editorial-style views (e.g., Wizard) to create a premium, non-generic feel.
