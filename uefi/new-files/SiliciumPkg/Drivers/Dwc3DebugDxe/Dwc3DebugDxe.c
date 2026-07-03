#include <Uefi.h>
#include <Library/DebugLib.h>
#include <Library/UefiDriverEntryPoint.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Library/CacheMaintenanceLib.h>
#include <Protocol/GraphicsOutput.h>

EFI_STATUS
EFIAPI
Dwc3DebugDxeEntryPoint (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE *SystemTable)
{
  EFI_GRAPHICS_OUTPUT_PROTOCOL *Gop;
  EFI_STATUS                    Status;
  volatile UINT32              *FB;
  UINTN                         X, Y;
  UINT32                        Width, Height;
  UINT64                        FbBase;

  // Locate GOP to get exact framebuffer info
  Status = gBS->LocateProtocol (&gEfiGraphicsOutputProtocolGuid, NULL, (VOID **)&Gop);
  if (EFI_ERROR (Status) || Gop == NULL || Gop->Mode == NULL) {
    // GOP not available - use hardcoded defaults
    FbBase = 0xE4D00000;
    Width  = 1080;
    Height = 2400;
  } else {
    FbBase = Gop->Mode->FrameBufferBase;
    Width  = Gop->Mode->Info->HorizontalResolution;
    Height = Gop->Mode->Info->VerticalResolution;
  }

  FB = (volatile UINT32 *)(UINTN)FbBase;

  // Fill entire framebuffer with visible pattern
  for (Y = 0; Y < Height; Y++) {
    for (X = 0; X < Width; X++) {
      if (((Y / 200) + (X / 200)) % 2 == 0) {
        FB[Y * Width + X] = 0x0000FF00; // Green
      } else {
        FB[Y * Width + X] = 0x000000FF; // Blue
      }
    }
  }

  // Also write marker at 0x9FFFE000 so we can detect if driver ran
  volatile UINT64 *Marker = (volatile UINT64 *)0x9FFFE000;
  Marker[0] = 0xDEADBEEFCAFEBABEULL;
  Marker[1] = FbBase;

  // Flush caches to ensure framebuffer is visible
  WriteBackInvalidateDataCacheRange ((VOID *)(UINTN)FbBase, Width * Height * 4);
  WriteBackInvalidateDataCacheRange ((VOID *)0x9FFFE000, 16);

  // Stall 15 seconds so user can see
  gBS->Stall (15000000);

  return EFI_SUCCESS;
}
