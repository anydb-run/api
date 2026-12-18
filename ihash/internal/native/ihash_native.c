#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <moonbit.h>
#if defined(__x86_64__)
#include <immintrin.h>
#endif

#define M_CTR 0xD1B54A32D192ED03ULL

__attribute__((aligned(64))) static const uint8_t SV0[16] = {0xb3,0x2f,0xf5,0xa2,0xb3,0x37,0x2c,0xcf,0xd1,0xa7,0x47,0x13,0xaa,0xc2,0x21,0x2a};
__attribute__((aligned(64))) static const uint8_t LANE[16][16] = {
  {0x6e,0x90,0x53,0xe7,0x97,0xa2,0x3a,0x0c,0x0d,0x92,0x4b,0xb3,0x93,0xbb,0x87,0xd2},
  {0x6d,0xc5,0xb4,0x56,0x2c,0x2e,0x25,0x2c,0x3f,0x90,0x3f,0x6e,0x83,0xc1,0x28,0xc0},
  {0xcb,0xda,0x80,0xdf,0x3d,0x4b,0x3f,0x24,0xcb,0xe5,0x78,0x8e,0xca,0x71,0x3d,0x84},
  {0x69,0x59,0x22,0xd6,0x91,0xb7,0x88,0xac,0x99,0x79,0xa4,0xcd,0x0d,0x8c,0x6f,0x20},
  {0x90,0x03,0xb1,0x0f,0xd2,0x41,0xb9,0x17,0x42,0xde,0x8a,0x68,0x88,0x96,0x5c,0xbe},
  {0x10,0x56,0x31,0x0f,0x43,0x0e,0x5d,0x69,0x53,0x42,0xd3,0xd1,0x3b,0x63,0x30,0x23},
  {0x9a,0x94,0x3a,0xbc,0xf2,0x36,0xc5,0x0c,0x7b,0x22,0x65,0xfd,0x4c,0xe4,0x99,0xa2},
  {0xfb,0xb5,0x1a,0xc5,0xa5,0x0f,0xba,0xd7,0x9f,0x49,0x2c,0xaf,0x4f,0x1f,0x45,0x0e},
  {0x41,0x6d,0x43,0x29,0x60,0x15,0xb9,0x41,0x13,0x02,0xdc,0x8a,0x19,0xd6,0xf1,0x8c},
  {0xb9,0x99,0x54,0xbb,0x91,0x1b,0xc3,0x8b,0xf3,0x2a,0x4f,0x69,0x22,0x8d,0x8e,0x4f},
  {0x9f,0x59,0x54,0xf8,0xdf,0x72,0xcd,0x09,0xea,0x97,0x21,0x69,0x60,0xec,0x3d,0xba},
  {0xc4,0xb8,0x26,0x97,0xdf,0xc9,0xed,0x76,0xfa,0x03,0xcc,0x79,0x67,0xcb,0x89,0x8e},
  {0x47,0xc2,0x55,0xd2,0xff,0xda,0x91,0x44,0x37,0x64,0xbf,0x97,0x47,0x7b,0xfa,0xe3},
  {0xc4,0x4e,0xfe,0x30,0x1d,0x65,0x11,0x77,0x9b,0x3c,0x71,0x99,0xc8,0xf0,0x2c,0x61},
  {0x75,0xef,0x23,0x73,0x03,0x31,0x94,0xb4,0x0e,0x63,0x2c,0x87,0x7a,0x60,0xcf,0x8c},
  {0x25,0xc1,0x3f,0x73,0xd3,0xf3,0x25,0xc6,0x12,0x0b,0x42,0x85,0x2a,0x47,0x79,0x49}
};
__attribute__((aligned(64))) static const uint8_t LANE_SV0[16][16] = {
  {0xdd,0xbf,0xa6,0x45,0x24,0x95,0x16,0xc3,0xdc,0x35,0x0c,0xa0,0x39,0x79,0xa6,0xf8},
  {0xde,0xea,0x41,0xf4,0x9f,0x19,0x09,0xe3,0xee,0x37,0x78,0x7d,0x29,0x03,0x09,0xea},
  {0x78,0xf5,0x75,0x7d,0x8e,0x7c,0x13,0xeb,0x1a,0x42,0x3f,0x9d,0x60,0xb3,0x1c,0xae},
  {0xda,0x76,0xd7,0x74,0x22,0x80,0xa4,0x63,0x48,0xde,0xe3,0xde,0xa7,0x4e,0x4e,0x0a},
  {0x23,0x2c,0x44,0xad,0x61,0x76,0x95,0xd8,0x93,0x79,0xcd,0x7b,0x22,0x54,0x7d,0x94},
  {0xa3,0x79,0xc4,0xad,0xf0,0x39,0x71,0xa6,0x82,0xe5,0x94,0xc2,0x91,0xa1,0x11,0x09},
  {0x29,0xbb,0xcf,0x1e,0x41,0x01,0xe9,0xc3,0xaa,0x85,0x22,0xee,0xe6,0x26,0xb8,0x88},
  {0x48,0x9a,0xef,0x67,0x16,0x38,0x96,0x18,0x4e,0xee,0x6b,0xbc,0xe5,0xdd,0x64,0x24},
  {0xf2,0x42,0xb6,0x8b,0xd3,0x22,0x95,0x8e,0xc2,0xa5,0x9b,0x99,0xb3,0x14,0xd0,0xa6},
  {0x0a,0xb6,0xa1,0x19,0x22,0x2c,0xef,0x44,0x22,0x8d,0x08,0x7a,0x88,0x4f,0xaf,0x65},
  {0x2c,0x76,0xa1,0x5a,0x6c,0x45,0xe1,0xc6,0x3b,0x30,0x66,0x7a,0xca,0x2e,0x1c,0x90},
  {0x77,0x97,0xd3,0x35,0x6c,0xfe,0xc1,0xb9,0x2b,0xa4,0x8b,0x6a,0xcd,0x09,0xa8,0xa4},
  {0xf4,0xed,0xa0,0x70,0x4c,0xed,0xbd,0x8b,0xe6,0xc3,0xf8,0x84,0xed,0xb9,0xdb,0xc9},
  {0x77,0x61,0x0b,0x92,0xae,0x52,0x3d,0xb8,0x4a,0x9b,0x36,0x8a,0x62,0x32,0x0d,0x4b},
  {0xc6,0xc0,0xd6,0xd1,0xb0,0x06,0xb8,0x7b,0xdf,0xc4,0x6b,0x94,0xd0,0xa2,0xee,0xa6},
  {0x96,0xee,0xca,0xd1,0x60,0xc4,0x09,0x09,0xc3,0xac,0x05,0x96,0x80,0x85,0x58,0x63}
};
__attribute__((aligned(64))) static const uint8_t FIN[8][16] = {
  {0x41,0x2e,0xc6,0x7f,0xda,0x59,0xdf,0x02,0x77,0x78,0x07,0xb4,0xe1,0x49,0x54,0xc1},
  {0x39,0x00,0xf1,0x8a,0x20,0x41,0x71,0x98,0xeb,0x0b,0x51,0x11,0x5e,0x6a,0x8f,0x08},
  {0x13,0x43,0x8e,0x55,0xfb,0x83,0x22,0x5b,0xce,0xb8,0x10,0x49,0xc0,0xf1,0xe1,0x96},
  {0x5f,0x04,0xf8,0x92,0x8e,0x1a,0x08,0xda,0x7b,0x02,0xaf,0x59,0x1c,0x08,0xaf,0xa8},
  {0x3d,0xce,0x76,0xd0,0x6e,0xc4,0x15,0x9f,0x2c,0xa9,0xee,0xa0,0x2b,0x3e,0xb5,0x25},
  {0x26,0xd7,0x4d,0x3c,0x6a,0x2c,0x4d,0x9f,0x97,0x82,0x56,0x81,0x84,0x35,0x57,0x9e},
  {0x46,0x88,0x6f,0x97,0xe2,0xcc,0x03,0x64,0xbd,0x5a,0xac,0xbb,0x24,0x4b,0x12,0xcc},
  {0x05,0xb4,0xf0,0xc1,0x1b,0xe2,0x26,0x09,0x30,0xbd,0x26,0x2e,0xd6,0xdb,0x48,0x2e}
};
__attribute__((aligned(64))) static const uint8_t STREAM_KEY[16] = {0xa8,0x1e,0x45,0xc6,0x8d,0x39,0xe9,0xb8,0x1e,0x80,0x47,0x09,0xf2,0xf5,0x30,0xd1};
#if !(defined(__aarch64__) && defined(__ARM_FEATURE_AES))
static const uint8_t SBOX[256] = {0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16};
static const uint32_t T0[256] = {0xa56363c6U,0x847c7cf8U,0x997777eeU,0x8d7b7bf6U,0x0df2f2ffU,0xbd6b6bd6U,0xb16f6fdeU,0x54c5c591U,0x50303060U,0x03010102U,0xa96767ceU,0x7d2b2b56U,0x19fefee7U,0x62d7d7b5U,0xe6abab4dU,0x9a7676ecU,0x45caca8fU,0x9d82821fU,0x40c9c989U,0x877d7dfaU,0x15fafaefU,0xeb5959b2U,0xc947478eU,0x0bf0f0fbU,0xecadad41U,0x67d4d4b3U,0xfda2a25fU,0xeaafaf45U,0xbf9c9c23U,0xf7a4a453U,0x967272e4U,0x5bc0c09bU,0xc2b7b775U,0x1cfdfde1U,0xae93933dU,0x6a26264cU,0x5a36366cU,0x413f3f7eU,0x02f7f7f5U,0x4fcccc83U,0x5c343468U,0xf4a5a551U,0x34e5e5d1U,0x08f1f1f9U,0x937171e2U,0x73d8d8abU,0x53313162U,0x3f15152aU,0x0c040408U,0x52c7c795U,0x65232346U,0x5ec3c39dU,0x28181830U,0xa1969637U,0x0f05050aU,0xb59a9a2fU,0x0907070eU,0x36121224U,0x9b80801bU,0x3de2e2dfU,0x26ebebcdU,0x6927274eU,0xcdb2b27fU,0x9f7575eaU,0x1b090912U,0x9e83831dU,0x742c2c58U,0x2e1a1a34U,0x2d1b1b36U,0xb26e6edcU,0xee5a5ab4U,0xfba0a05bU,0xf65252a4U,0x4d3b3b76U,0x61d6d6b7U,0xceb3b37dU,0x7b292952U,0x3ee3e3ddU,0x712f2f5eU,0x97848413U,0xf55353a6U,0x68d1d1b9U,0x00000000U,0x2cededc1U,0x60202040U,0x1ffcfce3U,0xc8b1b179U,0xed5b5bb6U,0xbe6a6ad4U,0x46cbcb8dU,0xd9bebe67U,0x4b393972U,0xde4a4a94U,0xd44c4c98U,0xe85858b0U,0x4acfcf85U,0x6bd0d0bbU,0x2aefefc5U,0xe5aaaa4fU,0x16fbfbedU,0xc5434386U,0xd74d4d9aU,0x55333366U,0x94858511U,0xcf45458aU,0x10f9f9e9U,0x06020204U,0x817f7ffeU,0xf05050a0U,0x443c3c78U,0xba9f9f25U,0xe3a8a84bU,0xf35151a2U,0xfea3a35dU,0xc0404080U,0x8a8f8f05U,0xad92923fU,0xbc9d9d21U,0x48383870U,0x04f5f5f1U,0xdfbcbc63U,0xc1b6b677U,0x75dadaafU,0x63212142U,0x30101020U,0x1affffe5U,0x0ef3f3fdU,0x6dd2d2bfU,0x4ccdcd81U,0x140c0c18U,0x35131326U,0x2fececc3U,0xe15f5fbeU,0xa2979735U,0xcc444488U,0x3917172eU,0x57c4c493U,0xf2a7a755U,0x827e7efcU,0x473d3d7aU,0xac6464c8U,0xe75d5dbaU,0x2b191932U,0x957373e6U,0xa06060c0U,0x98818119U,0xd14f4f9eU,0x7fdcdca3U,0x66222244U,0x7e2a2a54U,0xab90903bU,0x8388880bU,0xca46468cU,0x29eeeec7U,0xd3b8b86bU,0x3c141428U,0x79dedea7U,0xe25e5ebcU,0x1d0b0b16U,0x76dbdbadU,0x3be0e0dbU,0x56323264U,0x4e3a3a74U,0x1e0a0a14U,0xdb494992U,0x0a06060cU,0x6c242448U,0xe45c5cb8U,0x5dc2c29fU,0x6ed3d3bdU,0xefacac43U,0xa66262c4U,0xa8919139U,0xa4959531U,0x37e4e4d3U,0x8b7979f2U,0x32e7e7d5U,0x43c8c88bU,0x5937376eU,0xb76d6ddaU,0x8c8d8d01U,0x64d5d5b1U,0xd24e4e9cU,0xe0a9a949U,0xb46c6cd8U,0xfa5656acU,0x07f4f4f3U,0x25eaeacfU,0xaf6565caU,0x8e7a7af4U,0xe9aeae47U,0x18080810U,0xd5baba6fU,0x887878f0U,0x6f25254aU,0x722e2e5cU,0x241c1c38U,0xf1a6a657U,0xc7b4b473U,0x51c6c697U,0x23e8e8cbU,0x7cdddda1U,0x9c7474e8U,0x211f1f3eU,0xdd4b4b96U,0xdcbdbd61U,0x868b8b0dU,0x858a8a0fU,0x907070e0U,0x423e3e7cU,0xc4b5b571U,0xaa6666ccU,0xd8484890U,0x05030306U,0x01f6f6f7U,0x120e0e1cU,0xa36161c2U,0x5f35356aU,0xf95757aeU,0xd0b9b969U,0x91868617U,0x58c1c199U,0x271d1d3aU,0xb99e9e27U,0x38e1e1d9U,0x13f8f8ebU,0xb398982bU,0x33111122U,0xbb6969d2U,0x70d9d9a9U,0x898e8e07U,0xa7949433U,0xb69b9b2dU,0x221e1e3cU,0x92878715U,0x20e9e9c9U,0x49cece87U,0xff5555aaU,0x78282850U,0x7adfdfa5U,0x8f8c8c03U,0xf8a1a159U,0x80898909U,0x170d0d1aU,0xdabfbf65U,0x31e6e6d7U,0xc6424284U,0xb86868d0U,0xc3414182U,0xb0999929U,0x772d2d5aU,0x110f0f1eU,0xcbb0b07bU,0xfc5454a8U,0xd6bbbb6dU,0x3a16162cU};
static const uint32_t T1[256] = {0x6363c6a5U,0x7c7cf884U,0x7777ee99U,0x7b7bf68dU,0xf2f2ff0dU,0x6b6bd6bdU,0x6f6fdeb1U,0xc5c59154U,0x30306050U,0x01010203U,0x6767cea9U,0x2b2b567dU,0xfefee719U,0xd7d7b562U,0xabab4de6U,0x7676ec9aU,0xcaca8f45U,0x82821f9dU,0xc9c98940U,0x7d7dfa87U,0xfafaef15U,0x5959b2ebU,0x47478ec9U,0xf0f0fb0bU,0xadad41ecU,0xd4d4b367U,0xa2a25ffdU,0xafaf45eaU,0x9c9c23bfU,0xa4a453f7U,0x7272e496U,0xc0c09b5bU,0xb7b775c2U,0xfdfde11cU,0x93933daeU,0x26264c6aU,0x36366c5aU,0x3f3f7e41U,0xf7f7f502U,0xcccc834fU,0x3434685cU,0xa5a551f4U,0xe5e5d134U,0xf1f1f908U,0x7171e293U,0xd8d8ab73U,0x31316253U,0x15152a3fU,0x0404080cU,0xc7c79552U,0x23234665U,0xc3c39d5eU,0x18183028U,0x969637a1U,0x05050a0fU,0x9a9a2fb5U,0x07070e09U,0x12122436U,0x80801b9bU,0xe2e2df3dU,0xebebcd26U,0x27274e69U,0xb2b27fcdU,0x7575ea9fU,0x0909121bU,0x83831d9eU,0x2c2c5874U,0x1a1a342eU,0x1b1b362dU,0x6e6edcb2U,0x5a5ab4eeU,0xa0a05bfbU,0x5252a4f6U,0x3b3b764dU,0xd6d6b761U,0xb3b37dceU,0x2929527bU,0xe3e3dd3eU,0x2f2f5e71U,0x84841397U,0x5353a6f5U,0xd1d1b968U,0x00000000U,0xededc12cU,0x20204060U,0xfcfce31fU,0xb1b179c8U,0x5b5bb6edU,0x6a6ad4beU,0xcbcb8d46U,0xbebe67d9U,0x3939724bU,0x4a4a94deU,0x4c4c98d4U,0x5858b0e8U,0xcfcf854aU,0xd0d0bb6bU,0xefefc52aU,0xaaaa4fe5U,0xfbfbed16U,0x434386c5U,0x4d4d9ad7U,0x33336655U,0x85851194U,0x45458acfU,0xf9f9e910U,0x02020406U,0x7f7ffe81U,0x5050a0f0U,0x3c3c7844U,0x9f9f25baU,0xa8a84be3U,0x5151a2f3U,0xa3a35dfeU,0x404080c0U,0x8f8f058aU,0x92923fadU,0x9d9d21bcU,0x38387048U,0xf5f5f104U,0xbcbc63dfU,0xb6b677c1U,0xdadaaf75U,0x21214263U,0x10102030U,0xffffe51aU,0xf3f3fd0eU,0xd2d2bf6dU,0xcdcd814cU,0x0c0c1814U,0x13132635U,0xececc32fU,0x5f5fbee1U,0x979735a2U,0x444488ccU,0x17172e39U,0xc4c49357U,0xa7a755f2U,0x7e7efc82U,0x3d3d7a47U,0x6464c8acU,0x5d5dbae7U,0x1919322bU,0x7373e695U,0x6060c0a0U,0x81811998U,0x4f4f9ed1U,0xdcdca37fU,0x22224466U,0x2a2a547eU,0x90903babU,0x88880b83U,0x46468ccaU,0xeeeec729U,0xb8b86bd3U,0x1414283cU,0xdedea779U,0x5e5ebce2U,0x0b0b161dU,0xdbdbad76U,0xe0e0db3bU,0x32326456U,0x3a3a744eU,0x0a0a141eU,0x494992dbU,0x06060c0aU,0x2424486cU,0x5c5cb8e4U,0xc2c29f5dU,0xd3d3bd6eU,0xacac43efU,0x6262c4a6U,0x919139a8U,0x959531a4U,0xe4e4d337U,0x7979f28bU,0xe7e7d532U,0xc8c88b43U,0x37376e59U,0x6d6ddab7U,0x8d8d018cU,0xd5d5b164U,0x4e4e9cd2U,0xa9a949e0U,0x6c6cd8b4U,0x5656acfaU,0xf4f4f307U,0xeaeacf25U,0x6565caafU,0x7a7af48eU,0xaeae47e9U,0x08081018U,0xbaba6fd5U,0x7878f088U,0x25254a6fU,0x2e2e5c72U,0x1c1c3824U,0xa6a657f1U,0xb4b473c7U,0xc6c69751U,0xe8e8cb23U,0xdddda17cU,0x7474e89cU,0x1f1f3e21U,0x4b4b96ddU,0xbdbd61dcU,0x8b8b0d86U,0x8a8a0f85U,0x7070e090U,0x3e3e7c42U,0xb5b571c4U,0x6666ccaaU,0x484890d8U,0x03030605U,0xf6f6f701U,0x0e0e1c12U,0x6161c2a3U,0x35356a5fU,0x5757aef9U,0xb9b969d0U,0x86861791U,0xc1c19958U,0x1d1d3a27U,0x9e9e27b9U,0xe1e1d938U,0xf8f8eb13U,0x98982bb3U,0x11112233U,0x6969d2bbU,0xd9d9a970U,0x8e8e0789U,0x949433a7U,0x9b9b2db6U,0x1e1e3c22U,0x87871592U,0xe9e9c920U,0xcece8749U,0x5555aaffU,0x28285078U,0xdfdfa57aU,0x8c8c038fU,0xa1a159f8U,0x89890980U,0x0d0d1a17U,0xbfbf65daU,0xe6e6d731U,0x424284c6U,0x6868d0b8U,0x414182c3U,0x999929b0U,0x2d2d5a77U,0x0f0f1e11U,0xb0b07bcbU,0x5454a8fcU,0xbbbb6dd6U,0x16162c3aU};
static const uint32_t T2[256] = {0x63c6a563U,0x7cf8847cU,0x77ee9977U,0x7bf68d7bU,0xf2ff0df2U,0x6bd6bd6bU,0x6fdeb16fU,0xc59154c5U,0x30605030U,0x01020301U,0x67cea967U,0x2b567d2bU,0xfee719feU,0xd7b562d7U,0xab4de6abU,0x76ec9a76U,0xca8f45caU,0x821f9d82U,0xc98940c9U,0x7dfa877dU,0xfaef15faU,0x59b2eb59U,0x478ec947U,0xf0fb0bf0U,0xad41ecadU,0xd4b367d4U,0xa25ffda2U,0xaf45eaafU,0x9c23bf9cU,0xa453f7a4U,0x72e49672U,0xc09b5bc0U,0xb775c2b7U,0xfde11cfdU,0x933dae93U,0x264c6a26U,0x366c5a36U,0x3f7e413fU,0xf7f502f7U,0xcc834fccU,0x34685c34U,0xa551f4a5U,0xe5d134e5U,0xf1f908f1U,0x71e29371U,0xd8ab73d8U,0x31625331U,0x152a3f15U,0x04080c04U,0xc79552c7U,0x23466523U,0xc39d5ec3U,0x18302818U,0x9637a196U,0x050a0f05U,0x9a2fb59aU,0x070e0907U,0x12243612U,0x801b9b80U,0xe2df3de2U,0xebcd26ebU,0x274e6927U,0xb27fcdb2U,0x75ea9f75U,0x09121b09U,0x831d9e83U,0x2c58742cU,0x1a342e1aU,0x1b362d1bU,0x6edcb26eU,0x5ab4ee5aU,0xa05bfba0U,0x52a4f652U,0x3b764d3bU,0xd6b761d6U,0xb37dceb3U,0x29527b29U,0xe3dd3ee3U,0x2f5e712fU,0x84139784U,0x53a6f553U,0xd1b968d1U,0x00000000U,0xedc12cedU,0x20406020U,0xfce31ffcU,0xb179c8b1U,0x5bb6ed5bU,0x6ad4be6aU,0xcb8d46cbU,0xbe67d9beU,0x39724b39U,0x4a94de4aU,0x4c98d44cU,0x58b0e858U,0xcf854acfU,0xd0bb6bd0U,0xefc52aefU,0xaa4fe5aaU,0xfbed16fbU,0x4386c543U,0x4d9ad74dU,0x33665533U,0x85119485U,0x458acf45U,0xf9e910f9U,0x02040602U,0x7ffe817fU,0x50a0f050U,0x3c78443cU,0x9f25ba9fU,0xa84be3a8U,0x51a2f351U,0xa35dfea3U,0x4080c040U,0x8f058a8fU,0x923fad92U,0x9d21bc9dU,0x38704838U,0xf5f104f5U,0xbc63dfbcU,0xb677c1b6U,0xdaaf75daU,0x21426321U,0x10203010U,0xffe51affU,0xf3fd0ef3U,0xd2bf6dd2U,0xcd814ccdU,0x0c18140cU,0x13263513U,0xecc32fecU,0x5fbee15fU,0x9735a297U,0x4488cc44U,0x172e3917U,0xc49357c4U,0xa755f2a7U,0x7efc827eU,0x3d7a473dU,0x64c8ac64U,0x5dbae75dU,0x19322b19U,0x73e69573U,0x60c0a060U,0x81199881U,0x4f9ed14fU,0xdca37fdcU,0x22446622U,0x2a547e2aU,0x903bab90U,0x880b8388U,0x468cca46U,0xeec729eeU,0xb86bd3b8U,0x14283c14U,0xdea779deU,0x5ebce25eU,0x0b161d0bU,0xdbad76dbU,0xe0db3be0U,0x32645632U,0x3a744e3aU,0x0a141e0aU,0x4992db49U,0x060c0a06U,0x24486c24U,0x5cb8e45cU,0xc29f5dc2U,0xd3bd6ed3U,0xac43efacU,0x62c4a662U,0x9139a891U,0x9531a495U,0xe4d337e4U,0x79f28b79U,0xe7d532e7U,0xc88b43c8U,0x376e5937U,0x6ddab76dU,0x8d018c8dU,0xd5b164d5U,0x4e9cd24eU,0xa949e0a9U,0x6cd8b46cU,0x56acfa56U,0xf4f307f4U,0xeacf25eaU,0x65caaf65U,0x7af48e7aU,0xae47e9aeU,0x08101808U,0xba6fd5baU,0x78f08878U,0x254a6f25U,0x2e5c722eU,0x1c38241cU,0xa657f1a6U,0xb473c7b4U,0xc69751c6U,0xe8cb23e8U,0xdda17cddU,0x74e89c74U,0x1f3e211fU,0x4b96dd4bU,0xbd61dcbdU,0x8b0d868bU,0x8a0f858aU,0x70e09070U,0x3e7c423eU,0xb571c4b5U,0x66ccaa66U,0x4890d848U,0x03060503U,0xf6f701f6U,0x0e1c120eU,0x61c2a361U,0x356a5f35U,0x57aef957U,0xb969d0b9U,0x86179186U,0xc19958c1U,0x1d3a271dU,0x9e27b99eU,0xe1d938e1U,0xf8eb13f8U,0x982bb398U,0x11223311U,0x69d2bb69U,0xd9a970d9U,0x8e07898eU,0x9433a794U,0x9b2db69bU,0x1e3c221eU,0x87159287U,0xe9c920e9U,0xce8749ceU,0x55aaff55U,0x28507828U,0xdfa57adfU,0x8c038f8cU,0xa159f8a1U,0x89098089U,0x0d1a170dU,0xbf65dabfU,0xe6d731e6U,0x4284c642U,0x68d0b868U,0x4182c341U,0x9929b099U,0x2d5a772dU,0x0f1e110fU,0xb07bcbb0U,0x54a8fc54U,0xbb6dd6bbU,0x162c3a16U};
static const uint32_t T3[256] = {0xc6a56363U,0xf8847c7cU,0xee997777U,0xf68d7b7bU,0xff0df2f2U,0xd6bd6b6bU,0xdeb16f6fU,0x9154c5c5U,0x60503030U,0x02030101U,0xcea96767U,0x567d2b2bU,0xe719fefeU,0xb562d7d7U,0x4de6ababU,0xec9a7676U,0x8f45cacaU,0x1f9d8282U,0x8940c9c9U,0xfa877d7dU,0xef15fafaU,0xb2eb5959U,0x8ec94747U,0xfb0bf0f0U,0x41ecadadU,0xb367d4d4U,0x5ffda2a2U,0x45eaafafU,0x23bf9c9cU,0x53f7a4a4U,0xe4967272U,0x9b5bc0c0U,0x75c2b7b7U,0xe11cfdfdU,0x3dae9393U,0x4c6a2626U,0x6c5a3636U,0x7e413f3fU,0xf502f7f7U,0x834fccccU,0x685c3434U,0x51f4a5a5U,0xd134e5e5U,0xf908f1f1U,0xe2937171U,0xab73d8d8U,0x62533131U,0x2a3f1515U,0x080c0404U,0x9552c7c7U,0x46652323U,0x9d5ec3c3U,0x30281818U,0x37a19696U,0x0a0f0505U,0x2fb59a9aU,0x0e090707U,0x24361212U,0x1b9b8080U,0xdf3de2e2U,0xcd26ebebU,0x4e692727U,0x7fcdb2b2U,0xea9f7575U,0x121b0909U,0x1d9e8383U,0x58742c2cU,0x342e1a1aU,0x362d1b1bU,0xdcb26e6eU,0xb4ee5a5aU,0x5bfba0a0U,0xa4f65252U,0x764d3b3bU,0xb761d6d6U,0x7dceb3b3U,0x527b2929U,0xdd3ee3e3U,0x5e712f2fU,0x13978484U,0xa6f55353U,0xb968d1d1U,0x00000000U,0xc12cededU,0x40602020U,0xe31ffcfcU,0x79c8b1b1U,0xb6ed5b5bU,0xd4be6a6aU,0x8d46cbcbU,0x67d9bebeU,0x724b3939U,0x94de4a4aU,0x98d44c4cU,0xb0e85858U,0x854acfcfU,0xbb6bd0d0U,0xc52aefefU,0x4fe5aaaaU,0xed16fbfbU,0x86c54343U,0x9ad74d4dU,0x66553333U,0x11948585U,0x8acf4545U,0xe910f9f9U,0x04060202U,0xfe817f7fU,0xa0f05050U,0x78443c3cU,0x25ba9f9fU,0x4be3a8a8U,0xa2f35151U,0x5dfea3a3U,0x80c04040U,0x058a8f8fU,0x3fad9292U,0x21bc9d9dU,0x70483838U,0xf104f5f5U,0x63dfbcbcU,0x77c1b6b6U,0xaf75dadaU,0x42632121U,0x20301010U,0xe51affffU,0xfd0ef3f3U,0xbf6dd2d2U,0x814ccdcdU,0x18140c0cU,0x26351313U,0xc32fececU,0xbee15f5fU,0x35a29797U,0x88cc4444U,0x2e391717U,0x9357c4c4U,0x55f2a7a7U,0xfc827e7eU,0x7a473d3dU,0xc8ac6464U,0xbae75d5dU,0x322b1919U,0xe6957373U,0xc0a06060U,0x19988181U,0x9ed14f4fU,0xa37fdcdcU,0x44662222U,0x547e2a2aU,0x3bab9090U,0x0b838888U,0x8cca4646U,0xc729eeeeU,0x6bd3b8b8U,0x283c1414U,0xa779dedeU,0xbce25e5eU,0x161d0b0bU,0xad76dbdbU,0xdb3be0e0U,0x64563232U,0x744e3a3aU,0x141e0a0aU,0x92db4949U,0x0c0a0606U,0x486c2424U,0xb8e45c5cU,0x9f5dc2c2U,0xbd6ed3d3U,0x43efacacU,0xc4a66262U,0x39a89191U,0x31a49595U,0xd337e4e4U,0xf28b7979U,0xd532e7e7U,0x8b43c8c8U,0x6e593737U,0xdab76d6dU,0x018c8d8dU,0xb164d5d5U,0x9cd24e4eU,0x49e0a9a9U,0xd8b46c6cU,0xacfa5656U,0xf307f4f4U,0xcf25eaeaU,0xcaaf6565U,0xf48e7a7aU,0x47e9aeaeU,0x10180808U,0x6fd5babaU,0xf0887878U,0x4a6f2525U,0x5c722e2eU,0x38241c1cU,0x57f1a6a6U,0x73c7b4b4U,0x9751c6c6U,0xcb23e8e8U,0xa17cddddU,0xe89c7474U,0x3e211f1fU,0x96dd4b4bU,0x61dcbdbdU,0x0d868b8bU,0x0f858a8aU,0xe0907070U,0x7c423e3eU,0x71c4b5b5U,0xccaa6666U,0x90d84848U,0x06050303U,0xf701f6f6U,0x1c120e0eU,0xc2a36161U,0x6a5f3535U,0xaef95757U,0x69d0b9b9U,0x17918686U,0x9958c1c1U,0x3a271d1dU,0x27b99e9eU,0xd938e1e1U,0xeb13f8f8U,0x2bb39898U,0x22331111U,0xd2bb6969U,0xa970d9d9U,0x07898e8eU,0x33a79494U,0x2db69b9bU,0x3c221e1eU,0x15928787U,0xc920e9e9U,0x8749ceceU,0xaaff5555U,0x50782828U,0xa57adfdfU,0x038f8c8cU,0x59f8a1a1U,0x09808989U,0x1a170d0dU,0x65dabfbfU,0xd731e6e6U,0x84c64242U,0xd0b86868U,0x82c34141U,0x29b09999U,0x5a772d2dU,0x1e110f0fU,0x7bcbb0b0U,0xa8fc5454U,0x6dd6bbbbU,0x2c3a1616U};
#endif

static inline uint32_t rd32_u(const uint8_t *p) {
  uint32_t v;
  memcpy(&v, p, 4);
  return v;
}

__attribute__((unused)) static inline uint64_t rd64_u(const uint8_t *p) {
  uint64_t v;
  memcpy(&v, p, 8);
  return v;
}

static inline uint32_t read_1_3_u(const uint8_t *p, int32_t len) {
  return (uint32_t)p[0] | ((uint32_t)p[len >> 1] << 8) | ((uint32_t)p[len - 1] << 16);
}

#if defined(__aarch64__) && defined(__ARM_FEATURE_AES)
#include <arm_neon.h>
typedef uint8x16_t aes_v;

static inline aes_v v_zero(void) { return vdupq_n_u8(0); }
static inline aes_v v_ld(const uint8_t *p) { return vld1q_u8(p); }
static inline void v_st(uint8_t *p, aes_v v) { vst1q_u8(p, v); }
static inline aes_v v_seed(uint64_t s) { return vreinterpretq_u8_u64(vdupq_n_u64(s)); }
static inline aes_v v_pair(uint64_t lo, uint64_t hi) {
  return vreinterpretq_u8_u64(vcombine_u64(vcreate_u64(lo), vcreate_u64(hi)));
}
static inline aes_v v_dup32(uint32_t x) { return vreinterpretq_u8_u32(vdupq_n_u32(x)); }
static inline aes_v v_xor(aes_v a, aes_v b) { return veorq_u8(a, b); }
static inline aes_v v_add64(aes_v a, aes_v b) {
  return vreinterpretq_u8_u64(vaddq_u64(vreinterpretq_u64_u8(a), vreinterpretq_u64_u8(b)));
}
static inline aes_v v_zip8(aes_v v) { return vzip1q_u8(v, vextq_u8(v, v, 8)); }
static inline uint64_t v_to_u64(aes_v v) { return vgetq_lane_u64(vreinterpretq_u64_u8(v), 0); }
static inline aes_v v_load_pair64(const uint8_t *p0, const uint8_t *p1) {
  return vreinterpretq_u8_u64(vcombine_u64(vld1_u64((const uint64_t *)p0), vld1_u64((const uint64_t *)p1)));
}
static inline aes_v v_pre_r1(aes_v a, aes_v b) { return vaesmcq_u8(vaeseq_u8(a, b)); }
static inline aes_v v_pre_fl(aes_v a, aes_v b) { return vaeseq_u8(a, b); }
static inline aes_v v_pre_enc(aes_v s, aes_v rk) { return veorq_u8(vaesmcq_u8(vaeseq_u8(s, vdupq_n_u8(0))), rk); }

#else
typedef struct { uint32_t w[4]; } aes_v;

static inline aes_v v_zero(void) { return (aes_v){{0, 0, 0, 0}}; }
static inline aes_v v_ld(const uint8_t *p) {
  return (aes_v){{rd32_u(p), rd32_u(p + 4), rd32_u(p + 8), rd32_u(p + 12)}};
}
static inline void v_st(uint8_t *p, aes_v v) { memcpy(p, v.w, 16); }
static inline aes_v v_pair(uint64_t lo, uint64_t hi) {
  return (aes_v){{(uint32_t)lo, (uint32_t)(lo >> 32), (uint32_t)hi, (uint32_t)(hi >> 32)}};
}
static inline aes_v v_seed(uint64_t s) { return v_pair(s, s); }
static inline aes_v v_dup32(uint32_t x) { return (aes_v){{x, x, x, x}}; }
static inline aes_v v_xor(aes_v a, aes_v b) {
  return (aes_v){{a.w[0] ^ b.w[0], a.w[1] ^ b.w[1], a.w[2] ^ b.w[2], a.w[3] ^ b.w[3]}};
}
static inline aes_v v_add64(aes_v a, aes_v b) {
  uint64_t al = (uint64_t)a.w[0] | ((uint64_t)a.w[1] << 32);
  uint64_t bl = (uint64_t)b.w[0] | ((uint64_t)b.w[1] << 32);
  uint64_t ah = (uint64_t)a.w[2] | ((uint64_t)a.w[3] << 32);
  uint64_t bh = (uint64_t)b.w[2] | ((uint64_t)b.w[3] << 32);
  return v_pair(al + bl, ah + bh);
}
static inline aes_v v_zip8(aes_v v) {
  uint8_t s[16];
  memcpy(s, v.w, 16);
  uint8_t z[16] = {s[0],s[8],s[1],s[9],s[2],s[10],s[3],s[11],s[4],s[12],s[5],s[13],s[6],s[14],s[7],s[15]};
  return v_ld(z);
}
static inline uint64_t v_to_u64(aes_v v) { return (uint64_t)v.w[0] | ((uint64_t)v.w[1] << 32); }
static inline aes_v v_load_pair64(const uint8_t *p0, const uint8_t *p1) {
  return v_pair(rd64_u(p0), rd64_u(p1));
}
static inline aes_v v_pre_r1(aes_v a, aes_v b) {
  aes_v s = v_xor(a, b);
  uint32_t c0 = s.w[0], c1 = s.w[1], c2 = s.w[2], c3 = s.w[3];
  return (aes_v){{
    T0[c0 & 0xFF] ^ T1[(c1 >> 8) & 0xFF] ^ T2[(c2 >> 16) & 0xFF] ^ T3[c3 >> 24],
    T0[c1 & 0xFF] ^ T1[(c2 >> 8) & 0xFF] ^ T2[(c3 >> 16) & 0xFF] ^ T3[c0 >> 24],
    T0[c2 & 0xFF] ^ T1[(c3 >> 8) & 0xFF] ^ T2[(c0 >> 16) & 0xFF] ^ T3[c1 >> 24],
    T0[c3 & 0xFF] ^ T1[(c0 >> 8) & 0xFF] ^ T2[(c1 >> 16) & 0xFF] ^ T3[c2 >> 24]
  }};
}
static inline aes_v v_pre_fl(aes_v a, aes_v b) {
  aes_v s = v_xor(a, b);
  uint32_t c0 = s.w[0], c1 = s.w[1], c2 = s.w[2], c3 = s.w[3];
  return (aes_v){{
    (uint32_t)SBOX[c0 & 0xFF] | ((uint32_t)SBOX[(c1 >> 8) & 0xFF] << 8) |
      ((uint32_t)SBOX[(c2 >> 16) & 0xFF] << 16) | ((uint32_t)SBOX[c3 >> 24] << 24),
    (uint32_t)SBOX[c1 & 0xFF] | ((uint32_t)SBOX[(c2 >> 8) & 0xFF] << 8) |
      ((uint32_t)SBOX[(c3 >> 16) & 0xFF] << 16) | ((uint32_t)SBOX[c0 >> 24] << 24),
    (uint32_t)SBOX[c2 & 0xFF] | ((uint32_t)SBOX[(c3 >> 8) & 0xFF] << 8) |
      ((uint32_t)SBOX[(c0 >> 16) & 0xFF] << 16) | ((uint32_t)SBOX[c1 >> 24] << 24),
    (uint32_t)SBOX[c3 & 0xFF] | ((uint32_t)SBOX[(c0 >> 8) & 0xFF] << 8) |
      ((uint32_t)SBOX[(c1 >> 16) & 0xFF] << 16) | ((uint32_t)SBOX[c2 >> 24] << 24)
  }};
}
static inline aes_v v_pre_enc(aes_v s, aes_v rk) { return v_xor(v_pre_r1(s, v_zero()), rk); }
#endif

static inline aes_v v_load_short(const uint8_t *p, int32_t len) {
  if (len >= 8) {
    return len == 16 ? v_ld(p) : v_load_pair64(p, p + len - 8);
  }
  if (len >= 4) {
    uint64_t lo = (uint64_t)rd32_u(p);
    uint64_t hi = (uint64_t)rd32_u(p + len - 4);
    return v_pair(lo | (hi << 32), 0);
  }
  return len > 0 ? v_pair((uint64_t)read_1_3_u(p, len), 0) : v_zero();
}

static inline aes_v m_r1_zero(aes_v a, aes_v b) { return v_pre_r1(a, b); }
static inline aes_v m_acc_init(aes_v k, aes_v d) { return v_pre_r1(k, d); }
static inline aes_v m_acc_absorb(aes_v a, aes_v d) { return v_pre_r1(a, d); }
static inline aes_v m_r3_zero(aes_v x0, aes_v x1, aes_v x2, aes_v x3) {
  return v_pre_r1(v_pre_r1(v_pre_r1(x0, x1), x2), x3);
}
static inline aes_v m_r3_ff(aes_v x0, aes_v x1, aes_v k2) {
  aes_v u = v_pre_r1(v_pre_r1(x0, x1), k2);
  return v_add64(v_pre_r1(u, v_zero()), u);
}
static inline void m_finalize_hi(aes_v lo, aes_v q1, aes_v lk, aes_v *hi_out, int want_hi) {
  if (want_hi) {
    *hi_out = m_r3_zero(lo, v_xor(q1, v_ld(FIN[1])), lk, v_ld(FIN[2]));
  }
}
static inline aes_v m_finalize4_pre(aes_v l[4], aes_v lk, aes_v *hi_out, int want_hi) {
  aes_v z = v_zero();
  aes_v q0_a = v_pre_fl(l[0], lk);
  aes_v q1 = v_add64(v_pre_r1(l[1], z), l[3]);
  aes_v q1z = v_zip8(q1);
  aes_v s_a = v_pre_r1(q0_a, l[2]);
  aes_v u = v_pre_r1(s_a, q1z);
  aes_v lo = v_add64(v_pre_r1(u, z), u);
  m_finalize_hi(lo, q1z, lk, hi_out, want_hi);
  return lo;
}
static inline aes_v m_merge4(aes_v acc[4], aes_v lk, aes_v *hi_out, int want_hi) {
  return m_finalize4_pre(acc, lk, hi_out, want_hi);
}
static inline aes_v m_merge8(aes_v acc[8], aes_v lk, aes_v *hi_out, int want_hi) {
  aes_v p[4] = {
    v_pre_enc(acc[0], acc[4]), v_pre_enc(acc[1], acc[5]),
    v_pre_enc(acc[2], acc[6]), v_pre_enc(acc[3], acc[7])
  };
  return m_finalize4_pre(p, lk, hi_out, want_hi);
}
static inline aes_v m_merge16(aes_v lo8[8], aes_v hi8[8], aes_v lk, aes_v *hi_out, int want_hi) {
  aes_v m[8], p[4];
  for (int i = 0; i < 8; i++) m[i] = v_pre_enc(lo8[i], hi8[i]);
  for (int i = 0; i < 4; i++) p[i] = v_pre_enc(m[i], m[i + 4]);
  return m_finalize4_pre(p, lk, hi_out, want_hi);
}
static inline aes_v m_compress_17_32(aes_v b0, aes_v k0, aes_v b1, aes_v k1, aes_v lk, aes_v *c_out) {
  aes_v a = v_pre_r1(b0, k0);
  aes_v c = v_pre_r1(b1, k1);
  aes_v a2 = v_pre_r1(a, lk);
  aes_v u = v_pre_r1(a2, c);
  *c_out = c;
  return v_add64(v_pre_r1(u, v_zero()), u);
}
static inline aes_v m_compress_33_64(aes_v b[4], aes_v k[4], aes_v lk, aes_v *hi_out, int want_hi) {
  aes_v h[4] = {
    v_pre_r1(b[0], k[0]), v_pre_r1(b[1], k[1]),
    v_pre_r1(b[2], k[2]), v_pre_r1(b[3], k[3])
  };
  return m_finalize4_pre(h, lk, hi_out, want_hi);
}
static inline void m_ctr_1(const aes_v rk[3], uint64_t blk, uint8_t *out, int do_xor) {
  aes_v x = v_pre_r1(v_pair(blk, blk * M_CTR), rk[0]);
  x = v_pre_r1(x, rk[1]);
  x = v_pre_fl(x, rk[2]);
  aes_v k = v_xor(x, rk[0]);
  v_st(out, do_xor ? v_xor(v_ld(out), k) : k);
}

static aes_v hash_core(const uint8_t *data, int32_t len, uint64_t seed, aes_v *hi_out, int want_hi) {
  if (len <= 16) {
    aes_v b = v_load_short(data, len);
    aes_v sv = seed == 0 ? v_ld(SV0) : m_r1_zero(v_seed(seed), v_ld(FIN[6]));
    aes_v lk = v_dup32((uint32_t)len);
    aes_v lo = m_r3_ff(b, sv, lk);
    m_finalize_hi(lo, sv, lk, hi_out, want_hi);
    return lo;
  }
  aes_v sv = seed == 0 ? v_zero() : m_r1_zero(v_seed(seed), v_ld(FIN[6]));
  const uint8_t (*lp)[16] = seed == 0 ? LANE_SV0 : LANE;
  aes_v lk = v_dup32((uint32_t)len);
  if (len <= 32) {
    aes_v k0 = seed == 0 ? v_ld(lp[0]) : v_xor(sv, v_ld(lp[0]));
    aes_v k1 = seed == 0 ? v_ld(lp[1]) : v_xor(sv, v_ld(lp[1]));
    aes_v c;
    aes_v lo = m_compress_17_32(v_ld(data), k0, v_ld(data + len - 16), k1, lk, &c);
    m_finalize_hi(lo, c, lk, hi_out, want_hi);
    return lo;
  }
  if (len <= 64) {
    aes_v k[4];
    for (int i = 0; i < 4; i++) k[i] = seed == 0 ? v_ld(lp[i]) : v_xor(sv, v_ld(lp[i]));
    aes_v b[4] = {v_ld(data), v_ld(data + 16), v_ld(data + len - 32), v_ld(data + len - 16)};
    return m_compress_33_64(b, k, lk, hi_out, want_hi);
  }
  if (len <= 128) {
    aes_v acc[4], h[4];
    for (int i = 0; i < 4; i++) {
      aes_v k = seed == 0 ? v_ld(lp[i]) : v_xor(sv, v_ld(lp[i]));
      h[i] = v_ld(data + i * 16);
      acc[i] = m_acc_init(k, h[i]);
    }
    const uint8_t *tail = data + len - 64;
    for (int i = 0; i < 4; i++) {
      int j = i ^ 2;
      acc[i] = m_acc_absorb(acc[i], v_add64(v_ld(tail + j * 16), h[j]));
    }
    return m_merge4(acc, lk, hi_out, want_hi);
  }
  if (len <= 512) {
    aes_v acc[4];
    for (int i = 0; i < 4; i++) {
      aes_v k = seed == 0 ? v_ld(lp[i]) : v_xor(sv, v_ld(lp[i]));
      acc[i] = m_acc_init(k, v_ld(data + i * 16));
    }
    const uint8_t *end = data + len;
    if (len <= 192) {
      const uint8_t *s0 = end - 128, *s1 = end - 64;
      for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(s0 + (i ^ 2) * 16));
      for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(s1 + i * 16));
    } else {
      const uint8_t *p1 = data + 64;
      for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(p1 + (i ^ 2) * 16));
      if (len > 256) {
        for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(data + 128 + i * 16));
        for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(data + 192 + (i ^ 2) * 16));
        if (len > 384) {
          for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(data + 256 + i * 16));
          for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(data + 320 + (i ^ 2) * 16));
        }
      }
      const uint8_t *s0 = end - 128, *s1 = end - 64;
      for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(s0 + i * 16));
      for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(s1 + (i ^ 2) * 16));
    }
    return m_merge4(acc, lk, hi_out, want_hi);
  }
  if (len <= 2048) {
    aes_v acc[8];
    for (int i = 0; i < 8; i++) {
      aes_v k = seed == 0 ? v_ld(lp[i]) : v_xor(sv, v_ld(lp[i]));
      acc[i] = m_acc_init(k, v_ld(data + i * 16));
    }
    const uint8_t *p = data + 128;
    int32_t rem = ((len - 1) >> 7) - 1;
    while (rem >= 2) {
      for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(p + 64 + i * 16));
      for (int i = 0; i < 4; i++) acc[i + 4] = m_acc_absorb(acc[i + 4], v_ld(p + i * 16));
      const uint8_t *p2 = p + 128;
      for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(p2 + i * 16));
      for (int i = 0; i < 4; i++) acc[i + 4] = m_acc_absorb(acc[i + 4], v_ld(p2 + 64 + i * 16));
      p += 256;
      rem -= 2;
    }
    if (rem == 1) {
      for (int i = 0; i < 4; i++) acc[i] = m_acc_absorb(acc[i], v_ld(p + 64 + i * 16));
      for (int i = 0; i < 4; i++) acc[i + 4] = m_acc_absorb(acc[i + 4], v_ld(p + i * 16));
    }
    const uint8_t *last = data + len - 128;
    for (int i = 0; i < 8; i++) acc[i] = m_acc_absorb(acc[i], v_ld(last + (i ^ 2) * 16));
    return m_merge8(acc, lk, hi_out, want_hi);
  }
  aes_v lo[8], hi[8];
  for (int i = 0; i < 8; i++) {
    aes_v kl = seed == 0 ? v_ld(lp[i]) : v_xor(sv, v_ld(lp[i]));
    aes_v kh = seed == 0 ? v_ld(lp[8 + i]) : v_xor(sv, v_ld(lp[8 + i]));
    lo[i] = m_acc_init(kl, v_ld(data + i * 16));
    hi[i] = m_acc_init(kh, v_ld(data + 128 + i * 16));
  }
  const uint8_t *p = data + 256;
  int32_t rem = ((len - 1) >> 8) - 1;
  while (rem >= 2) {
    for (int i = 0; i < 4; i++) {
      hi[i + 4] = m_acc_absorb(hi[i + 4], v_ld(p + i * 16));
      lo[i] = m_acc_absorb(lo[i], v_ld(p + (i + 4) * 16));
      lo[i + 4] = m_acc_absorb(lo[i + 4], v_ld(p + (i + 8) * 16));
      hi[i] = m_acc_absorb(hi[i], v_ld(p + (i + 12) * 16));
    }
    const uint8_t *p2 = p + 256;
    for (int i = 0; i < 4; i++) {
      lo[i] = m_acc_absorb(lo[i], v_ld(p2 + i * 16));
      lo[i + 4] = m_acc_absorb(lo[i + 4], v_ld(p2 + 64 + i * 16));
      hi[i] = m_acc_absorb(hi[i], v_ld(p2 + 128 + i * 16));
      hi[i + 4] = m_acc_absorb(hi[i + 4], v_ld(p2 + 192 + i * 16));
    }
    p += 512;
    rem -= 2;
  }
  if (rem == 1) {
    for (int i = 0; i < 4; i++) {
      hi[i + 4] = m_acc_absorb(hi[i + 4], v_ld(p + i * 16));
      lo[i] = m_acc_absorb(lo[i], v_ld(p + (i + 4) * 16));
      lo[i + 4] = m_acc_absorb(lo[i + 4], v_ld(p + (i + 8) * 16));
      hi[i] = m_acc_absorb(hi[i], v_ld(p + (i + 12) * 16));
    }
  }
  const uint8_t *last = data + len - 256;
  for (int i = 0; i < 4; i++) {
    lo[i] = m_acc_absorb(lo[i], v_ld(last + 128 + i * 16));
    lo[i + 4] = m_acc_absorb(lo[i + 4], v_ld(last + 192 + i * 16));
    hi[i] = m_acc_absorb(hi[i], v_ld(last + i * 16));
    hi[i + 4] = m_acc_absorb(hi[i + 4], v_ld(last + 64 + i * 16));
  }
  return m_merge16(lo, hi, lk, hi_out, want_hi);
}

static inline void ctr_core_fallback(
    const uint8_t *root, uint64_t blk, uint8_t *p, int32_t rem, int32_t do_xor) {
  aes_v r0 = v_ld(root);
  aes_v r1 = v_ld(root + 16);
  aes_v ks = v_ld(STREAM_KEY);
  aes_v rk[3] = {
    v_xor(r0, m_r1_zero(r1, ks)),
    v_xor(r1, v_ld(FIN[7])),
    v_xor(r0, ks)
  };
  if (rem >= 128) {
    aes_v c[8];
    for (int i = 0; i < 8; i++) {
      uint64_t v = blk + (uint64_t)i;
      c[i] = v_pair(v, v * M_CTR);
    }
    aes_v step8 = v_pair(8ULL, 8ULL * M_CTR);
    if (do_xor) {
      while (rem >= 128) {
        aes_v x[8];
        for (int i = 0; i < 8; i++) {
          x[i] = v_pre_r1(c[i], rk[0]);
          c[i] = v_add64(c[i], step8);
        }
        for (int i = 0; i < 8; i++) x[i] = v_pre_r1(x[i], rk[1]);
        for (int i = 0; i < 8; i++) x[i] = v_pre_fl(x[i], rk[2]);
        for (int i = 0; i < 8; i++) {
          uint8_t *q = p + i * 16;
          v_st(q, v_xor(v_ld(q), v_xor(x[i], rk[0])));
        }
        p += 128;
        blk += 8;
        rem -= 128;
      }
    } else {
      while (rem >= 128) {
        aes_v x[8];
        for (int i = 0; i < 8; i++) {
          x[i] = v_pre_r1(c[i], rk[0]);
          c[i] = v_add64(c[i], step8);
        }
        for (int i = 0; i < 8; i++) x[i] = v_pre_r1(x[i], rk[1]);
        for (int i = 0; i < 8; i++) x[i] = v_pre_fl(x[i], rk[2]);
        for (int i = 0; i < 8; i++) {
          v_st(p + i * 16, v_xor(x[i], rk[0]));
        }
        p += 128;
        blk += 8;
        rem -= 128;
      }
    }
  }
  while (rem >= 16) {
    m_ctr_1(rk, blk, p, do_xor);
    p += 16;
    blk += 1;
    rem -= 16;
  }
}

#if defined(__x86_64__)
static inline int ihash_has_aesni(void) {
  static int cached = -1;
  if (cached < 0) cached = __builtin_cpu_supports("aes") ? 1 : 0;
  return cached;
}

static inline int ihash_has_vaes(void) {
  static int cached = -1;
  if (cached < 0) {
    cached = (__builtin_cpu_supports("avx512f") &&
              __builtin_cpu_supports("avx512bw") &&
              __builtin_cpu_supports("avx512vl") &&
              __builtin_cpu_supports("vaes") &&
              __builtin_cpu_supports("aes")) ? 1 : 0;
  }
  return cached;
}

#define NI_ATTR __attribute__((target("aes")))
#define VAES_ATTR __attribute__((target("avx512f,avx512bw,avx512vl,vaes,aes")))

NI_ATTR static inline __m128i ni_ld(const uint8_t *p) { return _mm_loadu_si128((const __m128i *)p); }
NI_ATTR static inline void ni_st(uint8_t *p, __m128i v) { _mm_storeu_si128((__m128i *)p, v); }
NI_ATTR static inline __m128i ni_zip8(__m128i v) { return _mm_unpacklo_epi8(v, _mm_srli_si128(v, 8)); }
NI_ATTR static inline __m128i ni_r1_zero(__m128i a, __m128i b) { return _mm_aesenc_si128(_mm_xor_si128(a, b), _mm_setzero_si128()); }

NI_ATTR static inline __m128i ni_load_short(const uint8_t *p, int32_t len) {
  if (len >= 8) {
    return len == 16 ? ni_ld(p) : _mm_set_epi64x((long long)rd64_u(p + len - 8), (long long)rd64_u(p));
  }
  if (len >= 4) {
    uint64_t lo = (uint64_t)rd32_u(p);
    uint64_t hi = (uint64_t)rd32_u(p + len - 4);
    return _mm_set_epi64x(0, (long long)(lo | (hi << 32)));
  }
  return len > 0 ? _mm_set_epi64x(0, (long long)read_1_3_u(p, len)) : _mm_setzero_si128();
}

NI_ATTR static inline void ni_finalize_hi(__m128i lo, __m128i q1, __m128i lk, __m128i *hi_out, int want_hi) {
  if (want_hi) {
    __m128i s = _mm_xor_si128(lo, _mm_xor_si128(q1, ni_ld(FIN[1])));
    *hi_out = _mm_aesenc_si128(_mm_aesenc_si128(_mm_aesenc_si128(s, lk), ni_ld(FIN[2])), _mm_setzero_si128());
  }
}

NI_ATTR static inline __m128i ni_finalize4_lk(__m128i l[4], __m128i lk, __m128i *hi_out, int want_hi) {
  __m128i z = _mm_setzero_si128();
  __m128i q0 = _mm_aesenclast_si128(l[0], l[2]);
  __m128i q1 = _mm_add_epi64(_mm_aesenc_si128(l[1], z), l[3]);
  __m128i q1z = ni_zip8(q1);
  __m128i u = _mm_aesenc_si128(_mm_aesenc_si128(q0, q1z), z);
  __m128i lo = _mm_add_epi64(_mm_aesenc_si128(u, z), u);
  ni_finalize_hi(lo, q1z, lk, hi_out, want_hi);
  return lo;
}

NI_ATTR static __m128i ni_merge4(__m128i acc[4], __m128i lk, __m128i *hi_out, int want_hi) {
  __m128i z = _mm_setzero_si128();
  __m128i l[4] = {
    _mm_aesenc_si128(acc[0], lk), _mm_aesenc_si128(acc[1], z),
    _mm_aesenc_si128(acc[2], z), _mm_aesenc_si128(acc[3], z)
  };
  return ni_finalize4_lk(l, lk, hi_out, want_hi);
}

NI_ATTR static __m128i ni_merge8(__m128i acc[8], __m128i lk, __m128i *hi_out, int want_hi) {
  __m128i z = _mm_setzero_si128();
  __m128i p[4];
  for (int i = 0; i < 4; i++) {
    __m128i hi_end = _mm_aesenc_si128(acc[i + 4], i == 0 ? lk : z);
    p[i] = _mm_aesenc_si128(_mm_aesenc_si128(acc[i], z), hi_end);
  }
  return ni_finalize4_lk(p, lk, hi_out, want_hi);
}

NI_ATTR static __m128i ni_merge16(__m128i lo8[8], __m128i hi8[8], __m128i lk, __m128i *hi_out, int want_hi) {
  __m128i z = _mm_setzero_si128();
  __m128i m[8], p[4];
  for (int i = 0; i < 8; i++) {
    __m128i hi_end = _mm_aesenc_si128(hi8[i], i == 4 ? lk : z);
    m[i] = _mm_aesenc_si128(_mm_aesenc_si128(lo8[i], z), hi_end);
  }
  for (int i = 0; i < 4; i++) p[i] = _mm_aesenc_si128(m[i], m[i + 4]);
  return ni_finalize4_lk(p, lk, hi_out, want_hi);
}

NI_ATTR static __m128i ni_hash_core(
    const uint8_t *data, int32_t len, uint64_t seed, __m128i *hi_out, int want_hi) {
  __m128i z = _mm_setzero_si128();
  if (len <= 16) {
    __m128i b = ni_load_short(data, len);
    __m128i sv = seed == 0 ? ni_ld(SV0) : ni_r1_zero(_mm_set1_epi64x((long long)seed), ni_ld(FIN[6]));
    __m128i lk = _mm_set1_epi32((int)(uint32_t)len);
    __m128i u = _mm_aesenc_si128(_mm_aesenc_si128(_mm_xor_si128(b, sv), lk), z);
    __m128i lo = _mm_add_epi64(_mm_aesenc_si128(u, z), u);
    ni_finalize_hi(lo, sv, lk, hi_out, want_hi);
    return lo;
  }
  __m128i sv = seed == 0 ? z : ni_r1_zero(_mm_set1_epi64x((long long)seed), ni_ld(FIN[6]));
  const uint8_t (*lp)[16] = seed == 0 ? LANE_SV0 : LANE;
  __m128i lk = _mm_set1_epi32((int)(uint32_t)len);
  if (len <= 32) {
    __m128i k0 = seed == 0 ? ni_ld(lp[0]) : _mm_xor_si128(sv, ni_ld(lp[0]));
    __m128i k1 = seed == 0 ? ni_ld(lp[1]) : _mm_xor_si128(sv, ni_ld(lp[1]));
    __m128i a_lk = _mm_aesenc_si128(_mm_xor_si128(ni_ld(data), k0), lk);
    __m128i c = _mm_aesenc_si128(_mm_xor_si128(ni_ld(data + len - 16), k1), z);
    __m128i u = _mm_aesenc_si128(_mm_aesenc_si128(a_lk, c), z);
    __m128i lo = _mm_add_epi64(_mm_aesenc_si128(u, z), u);
    ni_finalize_hi(lo, c, lk, hi_out, want_hi);
    return lo;
  }
  if (len <= 64) {
    __m128i l[4];
    const uint8_t *bp[4] = {data, data + 16, data + len - 32, data + len - 16};
    for (int i = 0; i < 4; i++) {
      __m128i k = seed == 0 ? ni_ld(lp[i]) : _mm_xor_si128(sv, ni_ld(lp[i]));
      l[i] = _mm_aesenc_si128(_mm_xor_si128(ni_ld(bp[i]), k), i == 0 ? lk : z);
    }
    return ni_finalize4_lk(l, lk, hi_out, want_hi);
  }
  if (len <= 128) {
    __m128i acc[4], h[4];
    for (int i = 0; i < 4; i++) {
      __m128i k = seed == 0 ? ni_ld(lp[i]) : _mm_xor_si128(sv, ni_ld(lp[i]));
      h[i] = ni_ld(data + i * 16);
      acc[i] = _mm_xor_si128(k, h[i]);
    }
    const uint8_t *tail = data + len - 64;
    for (int i = 0; i < 4; i++) {
      int j = i ^ 2;
      acc[i] = _mm_aesenc_si128(acc[i], _mm_add_epi64(ni_ld(tail + j * 16), h[j]));
    }
    return ni_merge4(acc, lk, hi_out, want_hi);
  }
  if (len <= 512) {
    __m128i acc[4];
    for (int i = 0; i < 4; i++) {
      __m128i k = seed == 0 ? ni_ld(lp[i]) : _mm_xor_si128(sv, ni_ld(lp[i]));
      acc[i] = _mm_xor_si128(k, ni_ld(data + i * 16));
    }
    const uint8_t *end = data + len;
    if (len <= 192) {
      const uint8_t *s0 = end - 128, *s1 = end - 64;
      for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(s0 + (i ^ 2) * 16));
      for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(s1 + i * 16));
    } else {
      const uint8_t *p1 = data + 64;
      for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(p1 + (i ^ 2) * 16));
      if (len > 256) {
        for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(data + 128 + i * 16));
        for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(data + 192 + (i ^ 2) * 16));
        if (len > 384) {
          for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(data + 256 + i * 16));
          for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(data + 320 + (i ^ 2) * 16));
        }
      }
      const uint8_t *s0 = end - 128, *s1 = end - 64;
      for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(s0 + i * 16));
      for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(s1 + (i ^ 2) * 16));
    }
    return ni_merge4(acc, lk, hi_out, want_hi);
  }
  if (len <= 2048) {
    __m128i acc[8];
    for (int i = 0; i < 8; i++) {
      __m128i k = seed == 0 ? ni_ld(lp[i]) : _mm_xor_si128(sv, ni_ld(lp[i]));
      acc[i] = _mm_xor_si128(k, ni_ld(data + i * 16));
    }
    const uint8_t *p = data + 128;
    int32_t rem = ((len - 1) >> 7) - 1;
    while (rem >= 2) {
      for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(p + 64 + i * 16));
      for (int i = 0; i < 4; i++) acc[i + 4] = _mm_aesenc_si128(acc[i + 4], ni_ld(p + i * 16));
      const uint8_t *p2 = p + 128;
      for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(p2 + i * 16));
      for (int i = 0; i < 4; i++) acc[i + 4] = _mm_aesenc_si128(acc[i + 4], ni_ld(p2 + 64 + i * 16));
      p += 256;
      rem -= 2;
    }
    if (rem == 1) {
      for (int i = 0; i < 4; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(p + 64 + i * 16));
      for (int i = 0; i < 4; i++) acc[i + 4] = _mm_aesenc_si128(acc[i + 4], ni_ld(p + i * 16));
    }
    const uint8_t *last = data + len - 128;
    for (int i = 0; i < 8; i++) acc[i] = _mm_aesenc_si128(acc[i], ni_ld(last + (i ^ 2) * 16));
    return ni_merge8(acc, lk, hi_out, want_hi);
  }
  __m128i lo[8], hi[8];
  for (int i = 0; i < 8; i++) {
    __m128i kl = seed == 0 ? ni_ld(lp[i]) : _mm_xor_si128(sv, ni_ld(lp[i]));
    __m128i kh = seed == 0 ? ni_ld(lp[8 + i]) : _mm_xor_si128(sv, ni_ld(lp[8 + i]));
    lo[i] = _mm_xor_si128(kl, ni_ld(data + i * 16));
    hi[i] = _mm_xor_si128(kh, ni_ld(data + 128 + i * 16));
  }
  const uint8_t *p = data + 256;
  int32_t rem = ((len - 1) >> 8) - 1;
  while (rem >= 2) {
    for (int i = 0; i < 4; i++) {
      hi[i + 4] = _mm_aesenc_si128(hi[i + 4], ni_ld(p + i * 16));
      lo[i] = _mm_aesenc_si128(lo[i], ni_ld(p + (i + 4) * 16));
      lo[i + 4] = _mm_aesenc_si128(lo[i + 4], ni_ld(p + (i + 8) * 16));
      hi[i] = _mm_aesenc_si128(hi[i], ni_ld(p + (i + 12) * 16));
    }
    const uint8_t *p2 = p + 256;
    for (int i = 0; i < 4; i++) {
      lo[i] = _mm_aesenc_si128(lo[i], ni_ld(p2 + i * 16));
      lo[i + 4] = _mm_aesenc_si128(lo[i + 4], ni_ld(p2 + 64 + i * 16));
      hi[i] = _mm_aesenc_si128(hi[i], ni_ld(p2 + 128 + i * 16));
      hi[i + 4] = _mm_aesenc_si128(hi[i + 4], ni_ld(p2 + 192 + i * 16));
    }
    p += 512;
    rem -= 2;
  }
  if (rem == 1) {
    for (int i = 0; i < 4; i++) {
      hi[i + 4] = _mm_aesenc_si128(hi[i + 4], ni_ld(p + i * 16));
      lo[i] = _mm_aesenc_si128(lo[i], ni_ld(p + (i + 4) * 16));
      lo[i + 4] = _mm_aesenc_si128(lo[i + 4], ni_ld(p + (i + 8) * 16));
      hi[i] = _mm_aesenc_si128(hi[i], ni_ld(p + (i + 12) * 16));
    }
  }
  const uint8_t *last = data + len - 256;
  for (int i = 0; i < 4; i++) {
    lo[i] = _mm_aesenc_si128(lo[i], ni_ld(last + 128 + i * 16));
    lo[i + 4] = _mm_aesenc_si128(lo[i + 4], ni_ld(last + 192 + i * 16));
    hi[i] = _mm_aesenc_si128(hi[i], ni_ld(last + i * 16));
    hi[i + 4] = _mm_aesenc_si128(hi[i + 4], ni_ld(last + 64 + i * 16));
  }
  return ni_merge16(lo, hi, lk, hi_out, want_hi);
}

NI_ATTR static inline void ni_ctr_rk(const uint8_t *root, __m128i rk[3]) {
  __m128i r0 = ni_ld(root);
  __m128i r1 = ni_ld(root + 16);
  __m128i ks = ni_ld(STREAM_KEY);
  rk[0] = _mm_xor_si128(r0, ni_r1_zero(r1, ks));
  rk[1] = _mm_xor_si128(r1, ni_ld(FIN[7]));
  rk[2] = _mm_xor_si128(r0, ks);
}

NI_ATTR static inline void ni_ctr_1(const __m128i rk[3], uint64_t blk, uint8_t *out, int do_xor) {
  __m128i x = _mm_xor_si128(_mm_set_epi64x((long long)(blk * M_CTR), (long long)blk), rk[0]);
  x = _mm_aesenc_si128(x, rk[1]);
  x = _mm_aesenc_si128(x, rk[2]);
  __m128i k = _mm_aesenclast_si128(x, rk[0]);
  ni_st(out, do_xor ? _mm_xor_si128(ni_ld(out), k) : k);
}

NI_ATTR static void ni_ctr_core(const uint8_t *root, uint64_t blk, uint8_t *p, int32_t rem, int32_t do_xor) {
  __m128i rk[3];
  ni_ctr_rk(root, rk);
  while (rem >= 128) {
    __m128i x[8];
    for (int i = 0; i < 8; i++) {
      uint64_t c = blk + (uint64_t)i;
      x[i] = _mm_xor_si128(_mm_set_epi64x((long long)(c * M_CTR), (long long)c), rk[0]);
    }
    for (int i = 0; i < 8; i++) x[i] = _mm_aesenc_si128(x[i], rk[1]);
    for (int i = 0; i < 8; i++) x[i] = _mm_aesenc_si128(x[i], rk[2]);
    for (int i = 0; i < 8; i++) {
      __m128i k = _mm_aesenclast_si128(x[i], rk[0]);
      uint8_t *q = p + i * 16;
      ni_st(q, do_xor ? _mm_xor_si128(ni_ld(q), k) : k);
    }
    p += 128;
    blk += 8;
    rem -= 128;
  }
  while (rem >= 16) {
    ni_ctr_1(rk, blk, p, do_xor);
    p += 16;
    blk += 1;
    rem -= 16;
  }
}

VAES_ATTR static inline __m512i vaes_swap256(__m512i v) {
  return _mm512_shuffle_i64x2(v, v, 0x4E);
}

VAES_ATTR static inline __m512i vaes_k4(const uint8_t (*lp)[16], int base, __m512i sv512, int seed0) {
  __m512i k = _mm512_loadu_si512(&lp[base][0]);
  return seed0 ? k : _mm512_xor_si512(k, sv512);
}

VAES_ATTR static __m128i vaes_hash_core(
    const uint8_t *data, int32_t len, uint64_t seed, __m128i *hi_out, int want_hi) {
  int seed0 = seed == 0;
  __m128i sv = seed0 ? _mm_setzero_si128() : ni_r1_zero(_mm_set1_epi64x((long long)seed), ni_ld(FIN[6]));
  __m512i sv512 = _mm512_broadcast_i32x4(sv);
  const uint8_t (*lp)[16] = seed0 ? LANE_SV0 : LANE;
  __m128i lk = _mm_set1_epi32((int)(uint32_t)len);
  __m512i z512 = _mm512_setzero_si512();
  __m512i lk0 = _mm512_maskz_broadcast_i32x4(0x0F, lk);

  if (len <= 128) {
    __m512i h = _mm512_loadu_si512(data);
    __m512i acc = _mm512_xor_si512(vaes_k4(lp, 0, sv512, seed0), h);
    __m512i tail = _mm512_loadu_si512(data + len - 64);
    acc = _mm512_aesenc_epi128(acc, vaes_swap256(_mm512_add_epi64(h, tail)));
    __m512i l = _mm512_aesenc_epi128(acc, lk0);
    __m128i out4[4] = {
      _mm512_extracti32x4_epi32(l, 0), _mm512_extracti32x4_epi32(l, 1),
      _mm512_extracti32x4_epi32(l, 2), _mm512_extracti32x4_epi32(l, 3)
    };
    return ni_finalize4_lk(out4, lk, hi_out, want_hi);
  }
  if (len <= 512) {
    __m512i acc = _mm512_xor_si512(vaes_k4(lp, 0, sv512, seed0), _mm512_loadu_si512(data));
    const uint8_t *end = data + len;
    if (len <= 192) {
      acc = _mm512_aesenc_epi128(acc, vaes_swap256(_mm512_loadu_si512(end - 128)));
      acc = _mm512_aesenc_epi128(acc, _mm512_loadu_si512(end - 64));
    } else {
      acc = _mm512_aesenc_epi128(acc, vaes_swap256(_mm512_loadu_si512(data + 64)));
      if (len > 256) {
        acc = _mm512_aesenc_epi128(acc, _mm512_loadu_si512(data + 128));
        acc = _mm512_aesenc_epi128(acc, vaes_swap256(_mm512_loadu_si512(data + 192)));
        if (len > 384) {
          acc = _mm512_aesenc_epi128(acc, _mm512_loadu_si512(data + 256));
          acc = _mm512_aesenc_epi128(acc, vaes_swap256(_mm512_loadu_si512(data + 320)));
        }
      }
      acc = _mm512_aesenc_epi128(acc, _mm512_loadu_si512(end - 128));
      acc = _mm512_aesenc_epi128(acc, vaes_swap256(_mm512_loadu_si512(end - 64)));
    }
    __m512i l = _mm512_aesenc_epi128(acc, lk0);
    __m128i out4[4] = {
      _mm512_extracti32x4_epi32(l, 0), _mm512_extracti32x4_epi32(l, 1),
      _mm512_extracti32x4_epi32(l, 2), _mm512_extracti32x4_epi32(l, 3)
    };
    return ni_finalize4_lk(out4, lk, hi_out, want_hi);
  }
  if (len <= 2048) {
    __m512i a0 = _mm512_xor_si512(vaes_k4(lp, 0, sv512, seed0), _mm512_loadu_si512(data));
    __m512i a1 = _mm512_xor_si512(vaes_k4(lp, 4, sv512, seed0), _mm512_loadu_si512(data + 64));
    const uint8_t *p = data + 128;
    int32_t rem = ((len - 1) >> 7) - 1;
    while (rem >= 2) {
      a0 = _mm512_aesenc_epi128(a0, _mm512_loadu_si512(p + 64));
      a1 = _mm512_aesenc_epi128(a1, _mm512_loadu_si512(p));
      a0 = _mm512_aesenc_epi128(a0, _mm512_loadu_si512(p + 128));
      a1 = _mm512_aesenc_epi128(a1, _mm512_loadu_si512(p + 192));
      p += 256;
      rem -= 2;
    }
    if (rem == 1) {
      a0 = _mm512_aesenc_epi128(a0, _mm512_loadu_si512(p + 64));
      a1 = _mm512_aesenc_epi128(a1, _mm512_loadu_si512(p));
    }
    const uint8_t *last = data + len - 128;
    a0 = _mm512_aesenc_epi128(a0, vaes_swap256(_mm512_loadu_si512(last)));
    a1 = _mm512_aesenc_epi128(a1, vaes_swap256(_mm512_loadu_si512(last + 64)));
    __m512i hi_end = _mm512_aesenc_epi128(a1, lk0);
    __m512i p4 = _mm512_aesenc_epi128(_mm512_aesenc_epi128(a0, z512), hi_end);
    __m128i out4[4] = {
      _mm512_extracti32x4_epi32(p4, 0), _mm512_extracti32x4_epi32(p4, 1),
      _mm512_extracti32x4_epi32(p4, 2), _mm512_extracti32x4_epi32(p4, 3)
    };
    return ni_finalize4_lk(out4, lk, hi_out, want_hi);
  }
  __m512i lo0 = _mm512_xor_si512(vaes_k4(lp, 0, sv512, seed0), _mm512_loadu_si512(data));
  __m512i lo1 = _mm512_xor_si512(vaes_k4(lp, 4, sv512, seed0), _mm512_loadu_si512(data + 64));
  __m512i hi0 = _mm512_xor_si512(vaes_k4(lp, 8, sv512, seed0), _mm512_loadu_si512(data + 128));
  __m512i hi1 = _mm512_xor_si512(vaes_k4(lp, 12, sv512, seed0), _mm512_loadu_si512(data + 192));
  const uint8_t *p = data + 256;
  int32_t rem = ((len - 1) >> 8) - 1;
  while (rem >= 2) {
    hi1 = _mm512_aesenc_epi128(hi1, _mm512_loadu_si512(p));
    lo0 = _mm512_aesenc_epi128(lo0, _mm512_loadu_si512(p + 64));
    lo1 = _mm512_aesenc_epi128(lo1, _mm512_loadu_si512(p + 128));
    hi0 = _mm512_aesenc_epi128(hi0, _mm512_loadu_si512(p + 192));
    lo0 = _mm512_aesenc_epi128(lo0, _mm512_loadu_si512(p + 256));
    lo1 = _mm512_aesenc_epi128(lo1, _mm512_loadu_si512(p + 320));
    hi0 = _mm512_aesenc_epi128(hi0, _mm512_loadu_si512(p + 384));
    hi1 = _mm512_aesenc_epi128(hi1, _mm512_loadu_si512(p + 448));
    p += 512;
    rem -= 2;
  }
  if (rem == 1) {
    hi1 = _mm512_aesenc_epi128(hi1, _mm512_loadu_si512(p));
    lo0 = _mm512_aesenc_epi128(lo0, _mm512_loadu_si512(p + 64));
    lo1 = _mm512_aesenc_epi128(lo1, _mm512_loadu_si512(p + 128));
    hi0 = _mm512_aesenc_epi128(hi0, _mm512_loadu_si512(p + 192));
  }
  const uint8_t *last = data + len - 256;
  lo0 = _mm512_aesenc_epi128(lo0, _mm512_loadu_si512(last + 128));
  lo1 = _mm512_aesenc_epi128(lo1, _mm512_loadu_si512(last + 192));
  hi0 = _mm512_aesenc_epi128(hi0, _mm512_loadu_si512(last));
  hi1 = _mm512_aesenc_epi128(hi1, _mm512_loadu_si512(last + 64));
  __m512i hi_end0 = _mm512_aesenc_epi128(hi0, z512);
  __m512i hi_end1 = _mm512_aesenc_epi128(hi1, lk0);
  __m512i m0 = _mm512_aesenc_epi128(_mm512_aesenc_epi128(lo0, z512), hi_end0);
  __m512i m1 = _mm512_aesenc_epi128(_mm512_aesenc_epi128(lo1, z512), hi_end1);
  __m512i p4 = _mm512_aesenc_epi128(m0, m1);
  __m128i out4[4] = {
    _mm512_extracti32x4_epi32(p4, 0), _mm512_extracti32x4_epi32(p4, 1),
    _mm512_extracti32x4_epi32(p4, 2), _mm512_extracti32x4_epi32(p4, 3)
  };
  return ni_finalize4_lk(out4, lk, hi_out, want_hi);
}

VAES_ATTR static inline __m512i vaes_ctr4(__m512i c, __m512i r0, __m512i r1, __m512i r2) {
  __m512i x = _mm512_xor_si512(c, r0);
  x = _mm512_aesenc_epi128(x, r1);
  x = _mm512_aesenc_epi128(x, r2);
  return _mm512_aesenclast_epi128(x, r0);
}

VAES_ATTR static void vaes_ctr_core(const uint8_t *root, uint64_t blk, uint8_t *p, int32_t rem, int32_t do_xor) {
  __m128i rk[3];
  ni_ctr_rk(root, rk);
  __m512i r0 = _mm512_broadcast_i32x4(rk[0]);
  __m512i r1 = _mm512_broadcast_i32x4(rk[1]);
  __m512i r2 = _mm512_broadcast_i32x4(rk[2]);
  __m512i c = _mm512_set_epi64(
    (long long)((blk + 3) * M_CTR), (long long)(blk + 3),
    (long long)((blk + 2) * M_CTR), (long long)(blk + 2),
    (long long)((blk + 1) * M_CTR), (long long)(blk + 1),
    (long long)(blk * M_CTR), (long long)blk);
  __m512i step4 = _mm512_set_epi64(
    (long long)(4 * M_CTR), 4LL, (long long)(4 * M_CTR), 4LL,
    (long long)(4 * M_CTR), 4LL, (long long)(4 * M_CTR), 4LL);
  if (do_xor) {
    while (rem >= 256) {
      __m512i c0 = c;
      __m512i c1 = _mm512_add_epi64(c0, step4);
      __m512i c2 = _mm512_add_epi64(c1, step4);
      __m512i c3 = _mm512_add_epi64(c2, step4);
      c = _mm512_add_epi64(c3, step4);
      __m512i x0 = _mm512_xor_si512(c0, r0), x1 = _mm512_xor_si512(c1, r0);
      __m512i x2 = _mm512_xor_si512(c2, r0), x3 = _mm512_xor_si512(c3, r0);
      x0 = _mm512_aesenc_epi128(x0, r1); x1 = _mm512_aesenc_epi128(x1, r1);
      x2 = _mm512_aesenc_epi128(x2, r1); x3 = _mm512_aesenc_epi128(x3, r1);
      x0 = _mm512_aesenc_epi128(x0, r2); x1 = _mm512_aesenc_epi128(x1, r2);
      x2 = _mm512_aesenc_epi128(x2, r2); x3 = _mm512_aesenc_epi128(x3, r2);
      __m512i k0 = _mm512_aesenclast_epi128(x0, r0);
      __m512i k1 = _mm512_aesenclast_epi128(x1, r0);
      __m512i k2 = _mm512_aesenclast_epi128(x2, r0);
      __m512i k3 = _mm512_aesenclast_epi128(x3, r0);
      _mm512_storeu_si512(p, _mm512_xor_si512(_mm512_loadu_si512(p), k0));
      _mm512_storeu_si512(p + 64, _mm512_xor_si512(_mm512_loadu_si512(p + 64), k1));
      _mm512_storeu_si512(p + 128, _mm512_xor_si512(_mm512_loadu_si512(p + 128), k2));
      _mm512_storeu_si512(p + 192, _mm512_xor_si512(_mm512_loadu_si512(p + 192), k3));
      p += 256;
      blk += 16;
      rem -= 256;
    }
  } else {
    while (rem >= 256) {
      __m512i c0 = c;
      __m512i c1 = _mm512_add_epi64(c0, step4);
      __m512i c2 = _mm512_add_epi64(c1, step4);
      __m512i c3 = _mm512_add_epi64(c2, step4);
      c = _mm512_add_epi64(c3, step4);
      __m512i x0 = _mm512_xor_si512(c0, r0), x1 = _mm512_xor_si512(c1, r0);
      __m512i x2 = _mm512_xor_si512(c2, r0), x3 = _mm512_xor_si512(c3, r0);
      x0 = _mm512_aesenc_epi128(x0, r1); x1 = _mm512_aesenc_epi128(x1, r1);
      x2 = _mm512_aesenc_epi128(x2, r1); x3 = _mm512_aesenc_epi128(x3, r1);
      x0 = _mm512_aesenc_epi128(x0, r2); x1 = _mm512_aesenc_epi128(x1, r2);
      x2 = _mm512_aesenc_epi128(x2, r2); x3 = _mm512_aesenc_epi128(x3, r2);
      _mm512_storeu_si512(p, _mm512_aesenclast_epi128(x0, r0));
      _mm512_storeu_si512(p + 64, _mm512_aesenclast_epi128(x1, r0));
      _mm512_storeu_si512(p + 128, _mm512_aesenclast_epi128(x2, r0));
      _mm512_storeu_si512(p + 192, _mm512_aesenclast_epi128(x3, r0));
      p += 256;
      blk += 16;
      rem -= 256;
    }
  }
  while (rem >= 64) {
    __m512i k = vaes_ctr4(c, r0, r1, r2);
    c = _mm512_add_epi64(c, step4);
    if (do_xor) k = _mm512_xor_si512(_mm512_loadu_si512(p), k);
    _mm512_storeu_si512(p, k);
    p += 64;
    blk += 4;
    rem -= 64;
  }
  while (rem >= 16) {
    ni_ctr_1(rk, blk, p, do_xor);
    p += 16;
    blk += 1;
    rem -= 16;
  }
}
#endif

MOONBIT_FFI_EXPORT uint64_t ihash_hash64_c(const uint8_t *data, int32_t off, int32_t len, uint64_t seed) {
#if defined(__x86_64__)
  if (len > 64 && ihash_has_vaes()) {
    __m128i unused;
    return (uint64_t)_mm_cvtsi128_si64(vaes_hash_core(data + off, len, seed, &unused, 0));
  }
  if (ihash_has_aesni()) {
    __m128i unused;
    return (uint64_t)_mm_cvtsi128_si64(ni_hash_core(data + off, len, seed, &unused, 0));
  }
#endif
  aes_v unused = v_zero();
  return v_to_u64(hash_core(data + off, len, seed, &unused, 0));
}

MOONBIT_FFI_EXPORT void ihash_hash128_c(const uint8_t *data, int32_t off, int32_t len, uint64_t seed, uint8_t *out) {
#if defined(__x86_64__)
  if (len > 64 && ihash_has_vaes()) {
    __m128i unused;
    _mm_storeu_si128((__m128i *)out, vaes_hash_core(data + off, len, seed, &unused, 0));
    return;
  }
  if (ihash_has_aesni()) {
    __m128i unused;
    _mm_storeu_si128((__m128i *)out, ni_hash_core(data + off, len, seed, &unused, 0));
    return;
  }
#endif
  aes_v unused = v_zero();
  v_st(out, hash_core(data + off, len, seed, &unused, 0));
}

MOONBIT_FFI_EXPORT void ihash_hash256_c(const uint8_t *data, int32_t off, int32_t len, uint64_t seed, uint8_t *out) {
#if defined(__x86_64__)
  if (len > 64 && ihash_has_vaes()) {
    __m128i hi;
    __m128i lo = vaes_hash_core(data + off, len, seed, &hi, 1);
    _mm_storeu_si128((__m128i *)out, lo);
    _mm_storeu_si128((__m128i *)(out + 16), hi);
    return;
  }
  if (ihash_has_aesni()) {
    __m128i hi;
    __m128i lo = ni_hash_core(data + off, len, seed, &hi, 1);
    _mm_storeu_si128((__m128i *)out, lo);
    _mm_storeu_si128((__m128i *)(out + 16), hi);
    return;
  }
#endif
  aes_v hi = v_zero();
  aes_v lo = hash_core(data + off, len, seed, &hi, 1);
  v_st(out, lo);
  v_st(out + 16, hi);
}

MOONBIT_FFI_EXPORT void ihash_ctr_c(
    const uint8_t *root, uint64_t blk, uint8_t *buf, int32_t off, int32_t len, int32_t do_xor) {
#if defined(__x86_64__)
  if (len >= 64 && ihash_has_vaes()) {
    vaes_ctr_core(root, blk, buf + off, len, do_xor);
    return;
  }
  if (ihash_has_aesni()) {
    ni_ctr_core(root, blk, buf + off, len, do_xor);
    return;
  }
#endif
  ctr_core_fallback(root, blk, buf + off, len, do_xor);
}

MOONBIT_FFI_EXPORT void ihash_ctr_u64_c(
    const uint8_t *root, uint64_t blk, uint64_t *buf, int32_t u64_off, int32_t byte_len) {
  ihash_ctr_c(root, blk, (uint8_t *)(buf + (size_t)u64_off), 0, byte_len, 0);
}
