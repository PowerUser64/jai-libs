// The heights of ImGui::ListBox that tests/api.jai's list_box_is_as_high_as_upstream_s compares with. After make_golden.py has built .build/oracle/plain:
//   g++ -std=c++11 -I.build/source tools/oracle/list_box.cpp .build/oracle/plain/imgui*.o -o .build/list_box -lpthread && .build/list_box
#include "imgui.h"
#include <stdio.h>
int main() {
    ImGui::CreateContext();
    ImGuiIO& io = ImGui::GetIO();
    io.IniFilename = NULL;
    io.BackendFlags |= ImGuiBackendFlags_RendererHasTextures;
    const char* items[] = { "a", "b", "c", "d", "e", "f", "g", "h", "i", "j" };
    for (int frame = 0; frame < 2; frame++) {
        io.DisplaySize = ImVec2(400, 1000);
        ImGui::NewFrame();
        ImGui::SetNextWindowPos(ImVec2(0, 0)); ImGui::SetNextWindowSize(ImVec2(400, 1000));
        ImGui::Begin("w");
        int idx = 0;
        struct { int count, rows; } cases[] = { { 3, 5 }, { 3, -1 }, { 10, -1 }, { 10, 4 }, { 0, -1 }, { 3, 0 } };
        for (auto c : cases) {
            ImGui::PushID(c.count * 100 + c.rows);
            ImGui::ListBox("list", &idx, items, c.count, c.rows);
            if (frame == 1) printf("%d items, %d rows: %g\n", c.count, c.rows, ImGui::GetItemRectSize().y);
            ImGui::PopID();
        }
        ImGui::End();
        ImGui::Render();
        for (ImTextureData* t : ImGui::GetPlatformIO().Textures) if (t->Status == ImTextureStatus_WantCreate) { t->SetTexID(1); t->SetStatus(ImTextureStatus_OK); }
    }
}
