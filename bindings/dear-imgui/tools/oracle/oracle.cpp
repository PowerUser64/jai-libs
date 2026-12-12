// The other side of tests/draw_data.jai: the same interface, clicked and typed into in the same way, written in C++ against Dear ImGui itself. Its output is
// tests/golden/draw_data.golden. tools/oracle/make_golden.py compiles and runs it, and says how.
//
//   oracle <draw_data.golden>     writes the file
//   oracle threads             runs the same on four threads at once, with a context each, for a build with ThreadSanitizer
#include "imgui.h"
#include "imgui_internal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <string>
#include <vector>
#include <thread>

extern "C" void imgui_shim_set_failure_handler(void (*)(const char*, const char*, int));

struct State
{
    float gain = 0.25f; int count = 3; bool muted = false; int shape = 1; ImVec4 color = ImVec4(0.2f, 0.4f, 0.8f, 1.0f);
    float triple[3] = { 1, 2, 3 }; double precise = 0.5; unsigned char small = 200; int picked = 2; int clicks = 0; unsigned flags = 1;
    char name[256] = "Ada"; float wave[40];
};

// Where each widget was in the last frame.
struct Place { ImVec2 low, high; ImVec2 middle() const { return ImVec2((low.x + high.x) * 0.5f, (low.y + high.y) * 0.5f); } };
enum { BUTTON, CHECKBOX, SLIDER, DRAG, COMBO, FIELD, TREE, LIST, TAB, PLACES };

static const int FRAMES = 60;

static void run(std::vector<uint8_t>* out)
{
    auto write = [&](const void* data, size_t size) { if (out) out->insert(out->end(), (const uint8_t*)data, (const uint8_t*)data + size); };
    auto write_int = [&](int64_t v) { write(&v, 8); };
    auto hash = [](uint64_t h, const void* data, size_t size) { for (size_t i = 0; i < size; i++) h = (h ^ ((const uint8_t*)data)[i]) * 0x100000001b3ull; return h; };

    ImGuiContext* ctx = ImGui::CreateContext();
    ImGui::SetCurrentContext(ctx);
    ImGuiIO& io = ImGui::GetIO();
    io.IniFilename = io.LogFilename = NULL;
    io.BackendFlags |= ImGuiBackendFlags_RendererHasVtxOffset | ImGuiBackendFlags_RendererHasTextures;
    io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard;
    State s;
    for (int i = 0; i < 40; i++) s.wave[i] = (float)((i * 7) % 11) / 11.0f;
    Place places[PLACES] = {};

    write_int(FRAMES);
    for (int frame = 0; frame < FRAMES; frame++)
    {
        // What the user does.
        auto move = [&](int place) { ImVec2 at = places[place].middle(); io.AddMousePosEvent(at.x, at.y); };
        switch (frame)
        {
        case 3:  move(BUTTON); break;
        case 4:  io.AddMouseButtonEvent(0, true); break;
        case 5:  io.AddMouseButtonEvent(0, false); break;
        case 7:  move(CHECKBOX); io.AddMouseButtonEvent(0, true); break;
        case 9:  io.AddMouseButtonEvent(0, false); break;
        case 11: io.AddMousePosEvent(places[SLIDER].low.x + 100, places[SLIDER].middle().y); io.AddMouseButtonEvent(0, true); break;
        case 13: io.AddMousePosEvent(places[SLIDER].low.x + 150, places[SLIDER].middle().y); break;
        case 14: io.AddMouseButtonEvent(0, false); break;
        case 16: move(DRAG); io.AddMouseButtonEvent(0, true); break;
        case 18: io.AddMousePosEvent(places[DRAG].middle().x + 40, places[DRAG].middle().y); break;
        case 20: io.AddMouseButtonEvent(0, false); break;
        case 22: move(COMBO); io.AddMouseButtonEvent(0, true); break;
        case 23: io.AddMouseButtonEvent(0, false); break;
        case 26: io.AddKeyEvent(ImGuiKey_DownArrow, true); break;
        case 27: io.AddKeyEvent(ImGuiKey_DownArrow, false); break;
        case 28: io.AddKeyEvent(ImGuiKey_Enter, true); break;
        case 29: io.AddKeyEvent(ImGuiKey_Enter, false); break;
        case 32: move(FIELD); io.AddMouseButtonEvent(0, true); break;
        case 33: io.AddMouseButtonEvent(0, false); break;
        case 35: io.AddKeyEvent(ImGuiKey_End, true); io.AddKeyEvent(ImGuiKey_End, false); break;
        case 37: io.AddInputCharactersUTF8(" L\xC3\xB6velace 100%"); break;
        case 40: io.AddKeyEvent(ImGuiKey_Backspace, true); io.AddKeyEvent(ImGuiKey_Backspace, false); break;
        case 42: move(TREE); io.AddMouseButtonEvent(0, true); break;
        case 43: io.AddMouseButtonEvent(0, false); break;
        case 45: move(LIST); io.AddMouseWheelEvent(0, -3); break;
        case 48: io.AddMouseButtonEvent(0, true); break;
        case 49: io.AddMouseButtonEvent(0, false); break;
        case 51: move(TAB); io.AddMouseButtonEvent(0, true); break;
        case 52: io.AddMouseButtonEvent(0, false); break;
        case 55: io.AddFocusEvent(false); break;
        }

        io.DisplaySize = ImVec2(800, 600);
        io.DisplayFramebufferScale = ImVec2(1, 1);
        io.DeltaTime = 1.0f / 60;
        ImGui::NewFrame();

        auto place = [&](int which) { places[which].low = ImGui::GetItemRectMin(); places[which].high = ImGui::GetItemRectMax(); };

        ImGui::SetNextWindowPos(ImVec2(20, 20));
        ImGui::SetNextWindowSize(ImVec2(360, 560));
        if (ImGui::Begin("Widgets", NULL, ImGuiWindowFlags_MenuBar))
        {
            if (ImGui::BeginMenuBar()) { if (ImGui::BeginMenu("File")) { ImGui::MenuItem("Open", "Ctrl+O"); ImGui::EndMenu(); } ImGui::EndMenuBar(); }
            ImGui::Text("Frame %d of %d: %.2f%%", frame, FRAMES, frame * 1.5);
            ImGui::TextColored(ImVec4(1, 0.5f, 0, 1), "Orange");
            ImGui::SameLine();
            ImGui::TextDisabled("Disabled");
            ImGui::TextWrapped("%s", "A longer text that does not fit on one line of this window, so that it has to be wrapped.");
            ImGui::BulletText("Point %d", 1);
            ImGui::LabelText("Label", "Value %d", 7);
            if (ImGui::Button("Press")) s.clicks++;
            place(BUTTON);
            ImGui::SameLine();
            ImGui::SmallButton("Small");
            ImGui::SameLine();
            ImGui::ArrowButton("arrow", ImGuiDir_Right);
            ImGui::Checkbox("Muted", &s.muted);
            place(CHECKBOX);
            ImGui::SameLine();
            ImGui::CheckboxFlags("Flags", &s.flags, 3u);
            ImGui::RadioButton("Zero", &s.picked, 0); ImGui::SameLine(); ImGui::RadioButton("Two", &s.picked, 2);
            ImGui::SliderFloat("Gain", &s.gain, 0, 1, "%.2f dB");
            place(SLIDER);
            ImGui::DragInt("Count", &s.count, 0.5f, 0, 100, "%d %%");
            place(DRAG);
            ImGui::DragFloat3("Triple", s.triple, 0.1f);
            ImGui::InputScalar("Precise", ImGuiDataType_Double, &s.precise, NULL, NULL, "%.5f");
            unsigned char lo = 0, hi = 255;
            ImGui::SliderScalar("Small", ImGuiDataType_U8, &s.small, &lo, &hi, "%u");
            const char* shapes[] = { "SINE", "SAW", "SQUARE", "NOISE" };
            ImGui::Combo("Shape", &s.shape, shapes, 4);
            place(COMBO);
            ImGui::InputTextWithHint("Name", "nobody", s.name, sizeof(s.name));
            place(FIELD);
            ImGui::ColorEdit4("Color", &s.color.x);
            ImGui::ProgressBar(0.4f);
            ImGui::PlotLines("Wave", s.wave, 40, 0, NULL, 0, 1, ImVec2(0, 40));
            bool open = ImGui::TreeNodeEx("Tree");
            place(TREE);
            if (open) { ImGui::Text("Leaf"); ImGui::TreePop(); }
        }
        ImGui::End();

        ImGui::SetNextWindowPos(ImVec2(400, 20));
        ImGui::SetNextWindowSize(ImVec2(380, 560));
        if (ImGui::Begin("More"))
        {
            if (ImGui::BeginTable("table", 3, ImGuiTableFlags_Borders | ImGuiTableFlags_RowBg | ImGuiTableFlags_Sortable))
            {
                ImGui::TableSetupColumn("Name"); ImGui::TableSetupColumn("Size", ImGuiTableColumnFlags_WidthFixed, 60); ImGui::TableSetupColumn("Note");
                ImGui::TableHeadersRow();
                for (int i = 0; i < 4; i++)
                {
                    ImGui::PushID(i);
                    ImGui::TableNextColumn(); ImGui::Text("Row %d", i);
                    ImGui::TableNextColumn(); ImGui::Text("%d", i * 100);
                    ImGui::TableNextColumn(); ImGui::SmallButton("x");
                    ImGui::PopID();
                }
                ImGui::EndTable();
            }
            if (ImGui::BeginChild("list", ImVec2(0, 120), ImGuiChildFlags_Borders))
            {
                ImGuiListClipper clipper;
                clipper.Begin(1000);
                while (clipper.Step()) for (int i = clipper.DisplayStart; i < clipper.DisplayEnd; i++) ImGui::Text("Line %d", i);
            }
            ImGui::EndChild();
            place(LIST);
            if (ImGui::BeginTabBar("tabs"))
            {
                if (ImGui::BeginTabItem("One")) { ImGui::Text("First page"); ImGui::EndTabItem(); }
                bool second = ImGui::BeginTabItem("Two");
                place(TAB);
                if (second) { ImGui::Text("Second page"); ImGui::EndTabItem(); }
                ImGui::EndTabBar();
            }
            ImGui::BeginDisabled(true); ImGui::Button("Can't", ImVec2(100, 0)); ImGui::EndDisabled();
            ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.6f, 0, 0, 1));
            ImGui::PushStyleVar(ImGuiStyleVar_FrameRounding, 6.0f);
            ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(12, 6));
            ImGui::Button("Styled");
            ImGui::PopStyleVar(2);
            ImGui::PopStyleColor();

            ImVec2 p = ImGui::GetCursorScreenPos();
            ImDrawList* list = ImGui::GetWindowDrawList();
            ImU32 blue = ImGui::ColorConvertFloat4ToU32(ImVec4(0.3f, 0.5f, 1, 0.8f));
            list->AddLine(ImVec2(p.x, p.y + 0.5f), ImVec2(p.x + 80, p.y + 40), blue, 2);
            list->AddRect(ImVec2(p.x + 90, p.y), ImVec2(p.x + 130, p.y + 40), blue, 5, 3);
            list->AddRectFilled(ImVec2(p.x + 140, p.y), ImVec2(p.x + 180, p.y + 40), blue, 8);
            list->AddCircle(ImVec2(p.x + 210, p.y + 20), 18, blue, 0, 2);
            list->AddCircleFilled(ImVec2(p.x + 255, p.y + 20), 18, blue);
            list->AddTriangleFilled(ImVec2(p.x + 280, p.y + 40), ImVec2(p.x + 300, p.y), ImVec2(p.x + 320, p.y + 40), blue);
            list->AddBezierCubic(ImVec2(p.x, p.y + 60), ImVec2(p.x + 60, p.y), ImVec2(p.x + 60, p.y + 120), ImVec2(p.x + 120, p.y + 60), blue, 1.5f);
            ImVec2 star[] = { ImVec2(p.x + 140, p.y + 50), ImVec2(p.x + 180, p.y + 90), ImVec2(p.x + 140, p.y + 70), ImVec2(p.x + 130, p.y + 90) };
            list->AddConcavePolyFilled(star, 4, blue);
            list->AddPolyline(star, 4, blue, 1.0f, ImDrawFlags_Closed);
            list->AddText(ImVec2(p.x + 200, p.y + 60), blue, "On the draw list");
        }
        ImGui::End();
        ImGui::Render();

        ImDrawData* data = ImGui::GetDrawData();
        for (ImTextureData* tex : *data->Textures)
            if (tex->Status == ImTextureStatus_WantCreate) { tex->SetTexID(1); tex->SetStatus(ImTextureStatus_OK); }
            else if (tex->Status == ImTextureStatus_WantUpdates) tex->SetStatus(ImTextureStatus_OK);
            else if (tex->Status == ImTextureStatus_WantDestroy && tex->UnusedFrames > 0) { tex->SetTexID(0); tex->SetStatus(ImTextureStatus_Destroyed); }

        // Per frame: the number of commands, vertices and indices that can be seen, and a hash of them. For the last frame, all of it.
        std::vector<uint8_t> commands, vertices;
        int64_t command_count = 0, corner_count = 0;
        for (ImDrawList* list : data->CmdLists)
            for (ImDrawCmd& c : list->CmdBuffer)
            {
                int x0 = ImMax((int)c.ClipRect.x, 0), y0 = ImMax((int)c.ClipRect.y, 0), x1 = ImMin((int)c.ClipRect.z, 800), y1 = ImMin((int)c.ClipRect.w, 600);
                if (c.ElemCount == 0 || x1 <= x0 || y1 <= y0) continue;
                int64_t head[] = { x0, y0, x1, y1, (int64_t)c.GetTexID(), (int64_t)c.ElemCount };
                commands.insert(commands.end(), (uint8_t*)head, (uint8_t*)(head + 6));
                for (unsigned i = 0; i < c.ElemCount; i++)
                {
                    const ImDrawVert& v = list->VtxBuffer[c.VtxOffset + list->IdxBuffer[c.IdxOffset + i]];
                    vertices.insert(vertices.end(), (uint8_t*)&v, (uint8_t*)(&v + 1));
                }
                command_count++;
                corner_count += c.ElemCount;
            }
        write_int(command_count);
        write_int(corner_count);
        write_int((int64_t)hash(hash(0xcbf29ce484222325ull, commands.data(), commands.size()), vertices.data(), vertices.size()));
        if (frame == FRAMES - 1) { write(commands.data(), commands.size()); write(vertices.data(), vertices.size()); }
    }

    // What the user has changed.
    write(&s.gain, 4); write_int(s.count); write_int(s.muted); write_int(s.shape); write_int(s.clicks);
    write_int((int64_t)strlen(s.name)); write(s.name, strlen(s.name));
    ImGui::DestroyContext(ctx);
}

int main(int argc, char** argv)
{
    if (argc != 2) return 2;
    if (!strcmp(argv[1], "threads"))
    {
        std::vector<uint8_t> results[4];
        std::vector<std::thread> threads;
        for (auto& r : results) threads.emplace_back([&r] { run(&r); });
        for (auto& t : threads) t.join();
        for (auto& r : results) if (r != results[0]) { printf("the threads' results differ\n"); return 1; }
        printf("four threads, %zu bytes each, all equal\n", results[0].size());
        return 0;
    }
    std::vector<uint8_t> out;
    run(&out);
    FILE* f = fopen(argv[1], "wb");
    if (!f || fwrite(out.data(), 1, out.size(), f) != out.size()) return 1;
    fclose(f);
    printf("wrote %s: %zu bytes\n", argv[1], out.size());
}
