;加载并初始化所有内核组件
;@ychen



;内存布局
initialize起始 equ 10_0000h - 10h;～10FFeF=initialize.Bin
预分配数据结构起始 equ 0FFFFh * 10h + 0FFFFh + 1;=10FFeFh + 1
MemoryManager起始 equ 20_0000h


;硬件架构参数
架构位宽 equ 16
段地址乘数 equ 16
最小页大小 equ 4096;4kb对齐～+20480

org 段地址乘数;+10h
bits 16
mov bl,bl;64位处理器架构标识


;将会修改所有寄存器
;无输入
;无输出
mov ax,initialize起始 / 段地址乘数
mov ds,ax
mov es,ax
mov ss,ax
mov esp,0FFFFh;临时栈，顺便清空ESP高位

mov si,字符串_间隔
call 实模式打印


;https://github.com/reactos/reactos/blob/master/boot/freeldr/freeldr/arch/realmode/amd64.S
;使用cpuid检查是否支持长模式，但在此之前先要检查是否支持cpuid
pushfd;读取EFlag扩展标志寄存器
mov ebx,[esp];保留EFlag寄存器
xor dword[esp],10_0000000000_0000000000b;反转第22位
popfd;写入EFlag扩展标志寄存器
pushfd
cmp [esp],ebx;扩展标志寄存器第21位可操作即可被置1或置0则代表支持cpuid指令
lahf;把EFlag寄存器低8位保存到AH寄存器
mov bl,ah
mov [esp],ebx;还原EFlag寄存器
popfd
jz 不支持CPUiD指令;EFlag寄存器里的第21位没有被改写

mov eax,1;https://www.geoffchappell.com/studies/windows/km/cpu/cpuid/00000001h/edx.htm
cpuid
test edx,10_0000b
jz 没有MSR寄存器

test edx,1000_0000b
jz 不支持MCE异常检查

mov eax,80000000h;检查cpuid所接受的最大功能号
cpuid
cmp eax,80000000h
jbe CPUiD指令不支持0x80000000系列参数

mov eax,80000001h
cpuid
bt edx,29;将EDX的第30比特放入CF标志位
jnc NoLongMode;Intel® 64 Intel® 64 Instruction Set Architecture


;开始加载文件
mov ah,12;功能号：打开文件或文件夹
mov bx,字符串_OSHAL
int 0F5h
jc 没有打开路径OSHAL

;mov si,字符串_回车加换行
;call 实模式打印
mov ah,12;功能号：打开文件或文件夹
mov bx,字符串_MEM
mov ecx,MemoryManager起始 + 最小页大小
int 0F5h
jc 没有搜索到文件MemoryManager


mov al,0;清空BSS段
mov cx,_空值变量结束 - _空值变量起始
mov edi,_堆起始;顺便清空高位
rep stosb


;https://www.ctyme.com/intr/rb-1741.htm https://wiki.osdev.org/Detecting_Memory_(x86)
;构建内存布局表
add di,24;增加1个用于判断普通的内存布局条目的间隙
push di;创建栈帧
push word _堆起始
push di
push di;内存映射表起始

普通的内存布局项起始 equ 0;普通的内存条目在后面，ACPi内存条目在前面，因为普通的内存条目较多，如果在前面则会频繁的移动后面别的内存条目
普通的内存布局项结束 equ 普通的内存布局项起始 + 2
ACPi的内存布局项起始 equ 普通的内存布局项结束 + 2
ACPi的内存布局项结束 equ ACPi的内存布局项起始+2
构建内存布局表函数的栈帧 equ ACPi的内存布局项结束+2

普通的内存布局项与ACPi的内存布局项之间的间隔 equ 24 * 4

mov eax,0e820h;有些BiOS需要清空高位
mov ebx,0;要获取的项的序号，项从0开始计数
mov ecx,20 + 4;获取的项大小，BiOS会判断此值如果小于20则返回异常
mov edx,'PAMS';SMAP注意大小端
;将会修改EAX，BX，CX，EDX寄存器
;输入如上所示
;输出如下所示
;+ 0，dq 基地址
;+ 8，dq 长度（以字节为单位）
;+ 16，dd 该地址范围的类型
;系统内存映射地址类型的值：
;1h 普通内存，可供操作系统使用
;2h 保留，不可用（例如系统ROM，内存映射设备）
;3h ACPi回收内存（读取ACPi表后可供操作系统使用）
;4h ACPi NVS内存（操作系统需要在NVS会话之间保存此内存）
;其他尚未定义，视为保留
int 15h
jc 不支持AXe820hint15h函数;第一次调用时设置进位意味着“不支持该功能”

cmp eax,'PAMS';成功后， EAX必须赋值为“SMAP”
jnz AXe820hint15h函数发生错误

;cmp ebx,0;EBX=0意味着列表只有1个（无价值的）条目
;jz AXe820hint15h函数发生错误

jmp 插入这里以保存第一次获取的条目

继续获取内存布局:
 mov eax,0e820h;EAX，ECX在每次int 0x15调用时都会被丢弃，因为EAX被BiOS赋值为用于验证是否成功的SMAP，ECX用于保存返回的项长度
 mov ecx,20 + 4;再次请求24个字节
 int 15h
 jc 结束获取内存布局

 插入这里以保存第一次获取的条目:
 mov edx,eax;'PAMS';重新赋值可能已修改的寄存器，EAX已被BIOS赋值为SMAP注意大小端
 jcxz 获取下一项;跳过任何0长度的条目
 
 mov esi,es:[di + 8];低位的uint32_t内存区域长度
 or esi,es:[di + 8 + 4];将其与高位uint32_t进行“或”操作以检查否为零
 jz 获取下一项;如果长度uint64_t为0，则跳过该条目
 
 cmp cl,20
 jz 保留普通的内存条目;无需复制到ACPi3.0内存条目表

 test byte es:[di + 20],1b;此位为零则表示此ACPi3.0条目无效
 jz 获取下一项;忽略此条目

 mov ax,cx;保留CX
 mov bp,di;保留Di
 mov si,di;把ACPi条目复制到前面的ACPi条目表中
 mov di,[esp + ACPi的内存布局项结束]
 shr cx,2; ÷ 4最大化复制
 rep movsd
 add [esp + ACPi的内存布局项结束],ax;把ACPi内存布局表增大一个条目的大小
 mov cx,[esp + 普通的内存布局项起始]
 sub cx,di;普通的内存布局项起始 - ACPi的内存布局项结束 = ACPi内存条目表与普通的内存条目表之间的间隙
 cmp cx,ax;此间隙至少还要能容纳一个同当前一样大小的ACPi条目
 xchg di,bp;恢复Di
 jae 获取下一项;无需增大ACPi内存条目表与普通内存条目表之间的间隙

 add bp,cx;把上面减去的值再加回去，BP已指向普通的内存条目表起始
 lea si,[di - 4];Si已指向普通的内存条目表结束
 mov cx,di
 sub cx,bp;普通的内存布局项结束 - 普通的内存布局项起始 = 普通的内存条目表大小
 add di,普通的内存布局项与ACPi的内存布局项之间的间隔 - 4
 shr cx,2; ÷ 4最大化复制
 ;sub si,4;修正差一错误
 ;sub di,4;修正差一错误
 std;倒序复制
 rep movsd
 cld;恢复正向
 sub di,20;抵掉下面的+20

 ;无需增大ACPi内存条目表与普通内存条目表之间的间隙:

 保留普通的内存条目:
 add di,20;推进到下一个位置以不覆盖此本项，因为BiOS不会帮我们推进

 获取下一项:
 cmp ebx,0;如果EBX项序号被BiOS重置为0，则所有的项已获取结束
jnz 继续获取内存布局

结束获取内存布局:
mov [esp + 普通的内存布局项结束],di
;mov eax,initialize起始;把实模式的地址转换为长模式的地址
;add ebx,eax
;add edi,eax
;add esi,eax
;add ebp,eax


mov si,[esp + 普通的内存布局项起始]
cmp si,di
jz 普通的内存布局表内没有条目

首次搜索空闲内存条目:
 cmp dword[si + 16],1;判断此段内存的属性，1表示空闲的内存
 jz 首次保存空闲内存条目

 add si,20 * 1
 cmp si,[esp + 普通的内存布局项结束]
jnz 首次搜索空闲内存条目;循环以继续搜索空闲内条目，直到普通内存布局表耗尽

mov si,字符串_没有搜索到空闲内存条目
jmp 显示字符串后暂停处理器

首次保存空闲内存条目:;第一次保存空闲内存条目时要做特殊处理，因为空闲内存表还未准备好且下面的代码会默认表内至少有1个条目
mov eax,[si]
mov ebx,[si + 4]
push di;创建栈帧
push di
sub di,普通的内存布局项与ACPi的内存布局项之间的间隔
dec sp
dec sp
push di
jmp 直接保存新的内存条目;不需要写完所有的赋值代码，只需要复用循环内的代码即可

空闲内存条目排序函数栈帧大小 equ 可回收的ACPi内存表结束 + 2
已排序的空闲内存表起始 equ 0;dw
已排序的空闲内存表结束 equ 已排序的空闲内存表起始 + 2
可回收的ACPi内存表起始 equ 已排序的空闲内存表结束 + 2
可回收的ACPi内存表结束 equ 可回收的ACPi内存表起始 + 2

搜索并保存空闲内存条目:;不要试图去除这个前置循环，因为下面的循环内有条目合并功能，你使用任何一个数前条目地址都可能触发错误的合并功能
 mov eax,[si];读取即将要保存的条目里的内存起始地址，现在EAX+EBX里保存了新一段内存的起始地址
 mov ebx,[si + 4]
 cmp dword[si + 16],1;判断此段内存的属性，1表示空闲的内存
 jnz 不是可用的空闲内存段

 cmp ebx,edx;新的内存段起始地址跟旧的内存段结束地址进行判断，如果新的起始地址大于旧的结束地址则表示没有任何重叠现象
 ja 直接保存新的内存条目;如果高位都大于那低位就不用判断了

 jb 准备检查新的内存条目是否与旧的内存条目重叠

 cmp eax,ecx
 ja 直接保存新的内存条目;这段内存没有跟前面的内存有任何的重叠

 ;jz 把新的内存条目拼接到前一条目的尾部

 准备检查新的内存条目是否与旧的内存条目重叠:
 mov [esp + 已排序的空闲内存表结束],di
 add eax,[si + 8];起始地址加上长度，现在EAX+EBX里保存了有重叠的内存结束地址
 adc ebx,[si + 8 + 4]

    判断是否与前一段内存重叠:
     ;插入重叠判断循环以跳过不可在首次执行的减值恢复:
     sub di,8 * 2;往后退一个旧条目
     cmp di,[esp + 可回收的ACPi内存表起始];移植本函数时注意这里有堆向下溢出的风险，但在本程序内永远也不会发生
     jb 向后移动空闲内存条目以腾出位置保存条目;已排序的空闲内存表已完结了

     cmp ebx,[di + 4];有重叠的内存结束地址跟旧条目里的内存起始地址进行判断，如果小于此条目里的起始地址则表示与此条目没有任何关联
     jb 判断是否与前一段内存重叠;;如果高位都大于那低位就不用判断了

     cmp eax,[di]
    jb 判断是否与前一段内存重叠;如果仅跟这一条目重叠那处理完这条目的部分以后就结束了！


 ;结束减起始你将会获得它俩之间的差值也就是间距，如果结束小于起始你减的话你将会获得负数这是没有意义的
 mov ecx,[di]
 mov edx,[di + 4]
 add ecx,[di + 8];起始地址加上长度，现在ECX+EDX里保存了旧条目的内存结束地址
 adc edx,[di + 8 + 4]
 cmp ecx,[si];使用旧条目的结束地址跟有重叠的起始地址进行判断，如果有重叠的起始地址小于旧条目内的结束地址则表示与此条目重叠
 mov ebp,edx;保留EDX
 sbb edx,[si + 4]
 jb 向后移动空闲内存条目以腾出位置保存条目;有重叠的内存条目不与任何旧条目重叠

 ;mov edx,ebp;恢复EDX
 sub eax,ecx;使用有重叠的结束地址减去旧的结束地址等于重叠地址超出旧地址的部分
 sbb ebx,ebp
 jb 有重叠的内存段没有比旧的内存向后多出一些;JBE不可以用等于，因为如果高位都是零然后下面又是大于就没有触发借位，到判断高位时由于是等于则会触发JZ但下面低位并不等于

 add [di + 8],eax;把超出的长度加到旧条目里的结尾处
 adc [di + 8 + 4],ebx

 有重叠的内存段没有比旧的内存向后多出一些:
 mov ecx,[di];读取起始地址，现在ECX+EDX里保存了旧条目里的起始地址
 mov edx,[di + 4]
 sub ecx,[si];使用旧条目里的起始地址减去有重叠条目里的起始地址，如果不变负数则说有重叠的地址小于旧条目的地址存在超出了旧条目开头以外的部分，现在我们把它拼接到旧条目的开头处
 sbb edx,[si + 4]
 mov bx,di;保留Di
 mov di,[esp + 已排序的空闲内存表结束];恢复Di
 jb 有重叠的内存条目已跟倒数第一个旧内存条目合并;开头处没有重叠以外的部分，所以有重叠的条目已经处理完毕了

 jecxz 短跳转到有重叠的内存条目已跟倒数第一个旧内存条目合并;如果低位即ECX是零也跳转，因为低位没有产生借位而高位也是零的话就不会产生跳转

 sub [bx],ecx;把超出的长度加到旧条目里的开头处
 sbb [bx + 4],edx
 add [bx + 8],ecx
 adc [bx + 8 + 4],edx

	mov di,bx;恢复Di
    mov si,bx;保留上一条目及其后续的起始地址
    mov eax,[bx];预先读取循环内的常量，现在EAX+EBX里保存了上一条目里内存的起始地址
    mov ebp,[bx + 4]

    检查是否有波及到更旧的内存条目:
     mov ebx,ebp;恢复EBX

     ;插入更旧的条目重叠判断循环以跳过不可在首次执行的减值恢复:
     sub di,8 * 2
     cmp di,[esp + 可回收的ACPi内存表起始]
     jb 有重叠的内存条目已覆盖所有更旧的条目;空闲内存表已耗尽，所有旧条目均已被覆盖

	 cmp eax,[di];使用上一条目里的内存起始地址减去更旧条目里的内存起始地址，如果不变负数则说明上一条目没有完全覆盖更旧的条目，现在我们把更旧的条目拼接到上一条目的开头处然后就停止检查前面的条目了
	 sbb ebx,[di + 4]
    jb 检查是否有波及到更旧的内存条目;已完全覆盖此条目，尝试检查更前面的条目

 ;并未完全覆盖这个更旧的条目:
 mov ecx,[di];起始地址加上长度，现在ECX+EDX里保存了更旧的条目里的内存结束地址
 mov edx,[di + 4]
 add ecx,[di + 8]
 adc edx,[di + 8 + 4]
 sub ecx,eax;使用更旧的条目里的内存结束地址减去上一条目里的内存起始地址进行判断，如果不变负数则说明两段内存有重叠，现在我们把它拼接到上一条目的开头处
 sbb edx,ebp
 jb 有重叠的内存条目已覆盖所有更旧的条目;没有跟这个更旧的条目有任何的覆盖

 xchg ecx,[di + 8];读取长度，现在ECX+EDX里保存了更旧条目里的内存长度
 xchg edx,[di + 8 + 4]
 sub ecx,[di + 8];使用更旧的段总长度减去已重叠的长度长度等于未重叠的长度
 sbb edx,[di + 8 + 4]
 sub [si],ecx;把更旧的条目多出的长度拼接到上一条目里的开头处
 sbb [si + 4],edx
 add [si + 8],ecx
 adc [si + 8 + 4],edx
 sub di,8 * 2;抵消下面的指针推进;jmp 把空闲内存表往前挪以丢弃所有被覆盖的条目

 有重叠的内存条目已覆盖所有更旧的条目:
 add di,8 * 2;把上面倒退的指针推回去

 ;把空闲内存表往前挪以丢弃所有被覆盖的条目:
 mov cx,si
 sub cx,[esp + 已排序的空闲内存表结束]
 shr cx,2; ÷ 4最大化复制
 rep movsd

 短跳转到有重叠的内存条目已跟倒数第一个旧内存条目合并:
 jmp 读取最后一个条目里的内存起始地址和长度;有重叠的内存条目已处理完毕

 向后移动空闲内存条目以腾出位置保存条目:;此条目是独立的，现在我们要给它腾出位置并单独保存
 mov bx,si;保留Si
 mov cx,[esp + 已排序的空闲内存表结束]
 add di,8 * 2;跳过此条目因为是大于此条目的结束地址才过来的所以不要移动此条目不能在此条目之前
 mov si,cx
 sub cx,di;结束地址减去起始地址等于两个地址之间的值也就是我们要复制的数据长度
 lea di,[si + 8 * 2];往前推进一个条目以空出一个间隙用于容纳有重叠的新条目
 std;倒序复制
 mov [esp + 已排序的空闲内存表结束],di;保留Di
 shr cx,2; ÷ 4最大化复制
 sub si,4;修正差一错误
 sub di,4;修正差一错误
 rep movsd
 cld;恢复正向
 mov eax,[bx];把重叠的条目复制到腾出的位置里
 mov esi,[bx + 4]
 mov ecx,[bx + 8]
 mov edx,[bx + 8 + 4]
 mov ds:[di - 8 - 8],eax
 mov ds:[di - 8 - 4],esi
 mov ds:[di - 8],ecx
 mov ds:[di - 4],edx
 mov si,bx;恢复Si
 mov di,[esp + 已排序的空闲内存表结束];恢复Di

 读取最后一个条目里的内存起始地址和长度:
 mov eax,[di - 8 - 8]
 mov ebx,[di - 8 - 4]
 mov ecx,[di - 8]
 mov edx,[di - 4]
 jmp 有重叠的内存条目已跟倒数第一个旧内存条目合并;插入完成，循环继续

 直接保存新的内存条目:
 mov ecx,[si + 8];读取此段内存的长度
 mov edx,[si + 8 + 4]
 mov [di],eax;保存此段内存的起始地址
 mov [di + 4],ebx
 mov [di + 8],ecx;保存此段内存的长度
 mov [di + 8 + 4],edx
 add di,8 * 2;有重叠的内存条目已处理完毕:
 
 有重叠的内存条目已跟倒数第一个旧内存条目合并:
 add ecx,eax;保留EAX
 adc edx,ebx;保留EBX

不是可用的空闲内存段:
 cmp dword[si + 16],3;判断此段内存的属性，3表示ACPi表所在的内存
 jnz 不是ACPi表内存

 mov bp,[esp + 可回收的ACPi内存表结束]
 cmp bp,[esp + 已排序的空闲内存表起始]
 jnz 无需把已排序的空闲内存表往前挪动

 mov bp,si;保留Si
 push cx
 mov si,[esp + 2 +已排序的空闲内存表结束]
 mov cx,si
 lea di,[si + 普通的内存布局项与ACPi的内存布局项之间的间隔]
 sub cx,[esp + 2 +可回收的ACPi内存表起始]
 sub si,4;修正差一错误
 sub di,4;修正差一错误
 shr cx,2; ÷ 4最大化复制
 std;倒序复制
 rep movsd
 cld;恢复正向
 add word[esp + 2 + 可回收的ACPi内存表起始],普通的内存布局项与ACPi的内存布局项之间的间隔
 xchg si,bp;恢复Si
 mov [esp + 2 + 已排序的空闲内存表结束],di
 pop cx

 无需把已排序的空闲内存表往前挪动:
 mov ds:[bp],eax
 mov ds:[bp + 4],ebx
 mov eax,[si + 8]
 mov ebx,[si + 8 + 4]
 mov ds:[bp + 8],eax
 mov ds:[bp + 8 + 4],ebx

 不是ACPi表内存:
 add si,20 * 1
 cmp si,[esp + 可回收的ACPi内存表起始]
jnz 搜索并保存空闲内存条目;循环以构筑空闲内存表

mov [esp + 已排序的空闲内存表结束],di


mov bx,[esp + 已排序的空闲内存表起始]
cmp bx,di
jz 已排序的空闲内存表里没有条目

cmp dword[bx + 4],0;第一个空闲内存条目里的内存起始地址高32位，如果高位都不是零那就不用接下来的操作了
jnz 空闲内存不是从0地址开始;BIOS提供的内存布局不符合传统的X86标准

cmp dword[bx],0;第一个空闲内存条目里的内存起始地址低32位
jnz 空闲内存不是从0地址开始

mov esi,0
mov edi,esi
mov eax,最小页大小 * 3;保留实模式的中断向量表，不要让内存管理框架破环了BiOS的中断向量表，保留后续两页给内核初始化程序使用，用于放置调度中心跳转代码
mov edx,esi
call 从空闲内存表中分割和保留内存段
jc 中断向量表所在的内存空间已被占用

mov esi,edx
mov edi,edx
call 记录从空闲内存表分割的内存大小

mov esi,60000h
;mov edi,0;不必重复清零，因为上面所要保留的0地址必然不会触发条目复制
mov eax,60000h + 10000h + 10000h;文件加载器所处的内存空间结尾，这段内存的结束地址必须要大于文件加载器的结尾
;mov edx,0
call 从空闲内存表中分割和保留内存段
jc 文件加载器所在的内存空间已被占用

mov esi,60000h
mov edi,edx;mov edi,0
call 记录从空闲内存表分割的内存大小

mov esi,100000h
mov edi,edx
mov eax,200000h;保留1MB到2MB处共1MB大小的内存，这是Kernelinitialize内核套件初始化程序所处的内存
;mov edx,0
call 从空闲内存表中分割和保留内存段
jc 内核套件初始化程序所在的内存空间已被占用

mov esi,100000h
mov edi,edx;mov edi,0
call 记录从空闲内存表分割的内存大小

mov esi,200000h
mov edi,edx
mov eax,400000h - 最小页大小;保留2MB到4MB处共2MB大小的内存，这是MemoryManagerFrame所处的内存
;mov edx,0
call 从空闲内存表中分割和保留内存段
jc 内核套件初始化程序所在的内存空间已被占用

mov esi,200000h
mov edi,edx;mov edi,0
call 记录从空闲内存表分割的内存大小


mov di,[esp + 已排序的空闲内存表结束];在已排序的空闲内存表里开头处第一个条目放置空闲内存表的长度和空闲内存表内的条目数
sub word[esp + 已排序的空闲内存表起始],8 * 2;注意释放内存时要把往前覆盖到的普通的内存布局项表末尾的16个字节也要释放掉
movzx eax,di
mov bx,[esp + 已排序的空闲内存表起始]
sub ax,bx
mov [bx + 8],eax
mov dword[bx + 8 + 4],0
shr ax,4; ÷ 16
mov [bx],eax
mov dword[bx + 4],0



;构建Kernelinitialize.Bin的内存页表
add di,最小页大小
and di,1111_0000_00000000b;清空Di低12位
add di,段地址乘数;别忘了实模式访问1mb以上内存需要偏移地址+10h，上面的AND指令会清除+10h我们要把它补回去
lea ebx,[edi + initialize起始];将CR3指向p4，PML4E
;mov ebx,initialize起始
mov cr3,ebx

;这是p1，PML4E
lea eax,[edi + 最小页大小 + initialize起始 + 111b];p2，PDPTE的位置
;or ax,111b;低12位是属性;应该使用1111内存页属性
;cld;正序
stosd
mov eax,0
mov cx,最小页大小 / 4 - 1;-1因为上面已经stosd一次了
rep stosd

;这是p2，PDPTE
lea eax,[edi+ 最小页大小 + initialize起始 + 111b];p3，PDE的位置
;or ax,111b
stosd
mov eax,0
mov cx,最小页大小 / 4 - 1
rep stosd

;这是p3，PDE
lea eax,[edi + 最小页大小 + initialize起始 + 111b];p4，PTE的位置
;or ax,111b
stosd
mov dword[di],0
;mov dword[di],0
;add di,4
mov eax,0
mov cx,最小页大小 / 4 - 1
rep stosd

;这是p4，PTE
;or ax,111b
mov dword[di],最小页大小 * 1 + 111b;物理地址的位置;映射第2页用于调度中心入口点代码
mov dword[di + 4],0
mov dword[di + 8],最小页大小 * 2 + 111b;映射第3页用于调度中心跳板代码
mov dword[di + 8 + 4],0
add di,8 + 8
;mov eax,0
mov cx,(10_0000h / 最小页大小 - 2) * 8 / 4;不映射前1MB的内存，- 2是因为上面已经STOSQ两次了
rep stosd
mov eax,initialize起始 + 段地址乘数 + 111b;开始正常映射内存
;or ax,111b
mov cx,10_0000h / 最小页大小;映射从1MB处开始的内存

构建本程序的物理地址项:
 mov [di],eax
 mov dword[di + 4],0
 add eax,最小页大小
 add di,8
loop 构建本程序的物理地址项
;当光标到达行底时应该做点什么，比如准备更大的缓冲区以减少字符移动次数来加快滚动



;https://wiki.osdev.org/ACPI https://uefi.org/htmlspecs/ACPI_Spec_6_4_html/05_ACPI_Software_Programming_Model/ACPI_Software_Programming_Model.html#finding-the-rsdp-on-ia-pc-systems
;搜索一下EDBA
mov ds,cx;CX已经被上面消耗成0
mov ax,[40eh];EDBA段指针
cmp ax,cx
jz 不存在EDBA

sub ax,(10000h - 1024) / 段地址乘数;把段地址减去一个段的大小然后增加需要搜索的活动空间，以将搜索地址转换成环形结束
mov si,0 - 1024;只需搜索1KB的范围大小

在BiOS内存区域里搜索RSDP:
mov ds,ax

搜索RSDP:;寻找RSDP或XSDP
 cmp dword[si],'RSD '
 jnz 推进到下一段RSDP所对齐的16位地址;开头的字母都不匹配就不用再继续判断下去了，直接跳到下一段

 cmp dword[si + 4],'PTR '
 jnz 推进到下一段RSDP所对齐的16位地址;后续的字母不匹配

 mov al,ch;CH是0
 mov bx,si;保留Si
 mov cl,20;把20个字节的数据相加

    循环计算RSDP的校验和:
     add al,[si];计算RSDP1.0版本的校验和
     inc si
    loop 循环计算RSDP的校验和

 cmp al,0;校验和必须是0
 jnz RSDP的前半部分检验和错误

 cmp byte[si + 15 - 20],0;判断版本号
 jz 搜索到了RSDP;RSDP1.0版本的校验和计算完成

 mov cl,36 - 20;把36字节的数据相加，上面已经加过20字节的数据了

    循环计算XSDP的校验和:
     add al,[si];计算RSDP2.0及以上版本的校验和
     inc si
    loop 循环计算XSDP的校验和

 cmp al,0;校验和必须是0
 jz 搜索到了XSDP;校验通过

 RSDP的前半部分检验和错误:
 mov si,bx;恢复Si

 推进到下一段RSDP所对齐的16位地址:
 add si,16;RSDP对齐的16字节
jnz 搜索RSDP

不存在EDBA:
mov bx,ds
mov ax,0e000h;要搜索的第一段BiOS内存起始
mov si,cx;CX是0
;mov cx,(0FFFFh + 1) / 16;搜索一整个64KB段
cmp bx,ax
jb 在BiOS内存区域里搜索RSDP

mov ax,0F000h;0e000到0FFFF是BiOS的内存区域
;mov cx,(0FFFF0h - 0e0000h) / 16;搜索整个BiOS的内存区域
cmp bx,ax;如果段寄存器已指向第二段BiOS内存起始表示已搜索完了整个BiOS的空间
jb 在BiOS内存区域里搜索RSDP

push word 2;压栈此值表示没有RSDT
jmp 没有搜索到RSDP

搜索到了RSDP:;RSDP1.0版本的校验和计算完成
push dword 0;把32位指针扩展成64位，清空RSDT所在的地址高32位
push dword[si - 4];读取RSDT所在的32位地址
push word 1;压栈此值表示有32位的RSDT
jmp 没有搜索到RSDP

搜索到了XSDP:
push dword[si - 12 + 4];读取XSDT所在的地址高32位
push dword[si - 12];读取XSDT所在的地址低32位
push word 0;压栈此值表示有64位的XSDT


没有搜索到RSDP:
mov ax,ss;initialize起始 / 段地址乘数
mov ds,ax

;mov dword[ContinueAddress],初始化内存管理进程 + initialize起始
mov ecx,0c0000080h;EFER MSR
rdmsr;将会修改EAX和EDX寄存器
or eax,1_00000000b;启用长模式
wrmsr
mov eax,cr4;https://www.cnblogs.com/onetrainee/p/12738275.html
or eax,1010_0000b;启用物理地址扩展PhysicalAddressExtension，PAE与A20门类似都是打开线路连接以支持更多的内存访问，PageGlobalEnabled全局页启用，PGE是启用全局页条目的支持开关，当修改CR3寄存器时那些带有全局属性的页条目将不会从TLB页表缓存中被移除和覆盖
mov cr4,eax
call 切换到长模式


bits 64
初始化内存管理进程:

TSS项起始 equ 0;https://os.phil-opp.com/double-fault-exceptions/#the-ist-and-tss
TSS预留的_1 equ TSS项起始 + 0
RSPDPL0 equ TSS预留的_1 + 4
RSPDPL1 equ RSPDPL0 + 8
RSPDLP2 equ RSPDPL1 + 8
TSS预留的_2 equ RSPDLP2 + 8
iST0 equ TSS预留的_2 + 8
iST1 equ iST0 + 8
iST2 equ iST1 + 8
iST3 equ iST2 + 8
iST4 equ iST3 + 8
iST5 equ iST4 + 8
iST6 equ iST5 + 8
iST7 equ iST6 + 8
TSS预留的_3 equ iST7 + 8
TSS预留的_4 equ TSS预留的_3 + 4
iOPB equ TSS预留的_4 + 2
TSS项大小 equ iOPB + 2

TSS表起始 equ 预分配数据结构起始 + 0
TSS表大小 equ TSS项大小 * 4


处理器信息块起始 equ 0;进程信息块只能保存本进程的基本信息，线程信息块只能保存本线程的寄存器块和一些基本信息只能保存，不是特殊情况不要读取线程控制块，把大量的常用数据放到处理器信息块以加快访问
处理器栈指针 equ 处理器信息块起始 + 0
正在运行的进程页表指针 equ 处理器栈指针 + 4
正在运行的线程信息块指针 equ 正在运行的进程页表指针 + 4
处理器信息块结束 equ 正在运行的线程信息块指针 +4

处理器状态表起始 equ TSS表起始 + TSS表大小
处理器信息表大小 equ 处理器信息块结束 * 4;支持4个处理器核心


系统调用项起始 equ 0
系统调用项属性 equ 系统调用项起始 + 0
系统调用进程页表指针 equ + 1
系统调用代码指针 equ 系统调用进程页表指针 + 8
系统调用项大小 equ 系统调用代码指针 + 8

系统调用表起始 equ 处理器状态表起始 + 处理器信息表大小
系统调用表大小 equ 系统调用项大小 * 10


进程控制块指针项起始 equ 0
进程控制块指针 equ 进程控制块指针项起始 + 0
进程控制块指针项大小 equ 进程控制块指针 + 4

进程控制块指针表起始 equ 系统调用表起始 + 系统调用表大小
进程控制块指针表大小 equ 进程控制块指针项大小 * 10


进程控制块起始 equ 0
进程页表指针 equ 进程控制块起始 + 0
进程共享内存表指针 equ 进程页表指针 + 4
进程打开文件表指针 equ 进程共享内存表指针 + 4
共用内存块起始 equ 进程打开文件表指针 + 4
共用内存块结束 equ 共用内存块起始 + 4
进程控制块大小 equ 共用内存块结束 + 4;=20

进程控制表起始 equ 进程控制块指针表起始 + 进程控制块指针表大小
进程控制表大小 equ 进程控制块大小 * 8


线程控制块指针项起始 equ 0
线程控制块指针 equ 线程控制块指针项起始 + 0
线程控制块指针项大小 equ 线程控制块指针 + 8

线程控制块指针表起始 equ 进程控制表起始 + 进程控制表大小
线程控制块指针表大小 equ 线程控制块指针项大小 * 8


线程控制块起始 equ 0
RAX寄存器 equ 线程控制块起始 + 0
RBX寄存器 equ RAX寄存器 + 8
RCX寄存器 equ RBX寄存器 + 8
RDX寄存器 equ RCX寄存器 + 8
RSi寄存器 equ RDX寄存器 + 8
RDi寄存器 equ RSi寄存器 + 8
RBP寄存器 equ RDi寄存器 + 8
RSP寄存器 equ RBP寄存器 + 8
R8寄存器 equ RSP寄存器 + 8
R9寄存器 equ R8寄存器 + 8
R10寄存器 equ R9寄存器 + 8
R11寄存器 equ R10寄存器 + 8
R12寄存器 equ R11寄存器 + 8
R13寄存器 equ R12寄存器 + 8
R14寄存器 equ R13寄存器 + 8
R15寄存器 equ R14寄存器 + 8
RiP寄存器 equ R15寄存器 + 8
RFLAGS寄存器 equ RiP寄存器 + 8
线程控制块大小 equ RFLAGS寄存器 + 8

线程控制表起始 equ 线程控制块指针表起始 + 线程控制块指针表大小
线程控制表大小 equ 线程控制块大小 * (10 * ( 进程控制表大小 / 10 ) )

预分配数据结构结束 equ 0+8


;开始初始化数据表结构
;输入EBX=MemoryManager的内存页表
lea ebp,[edi + initialize起始];保留EDi并加上initialize起始
mov eax,0;清空TSS项内的值
mov ecx,TSS项大小 * 2 / 8
mov edi,TSS表起始
rep stosq
mov qword[TSS表起始 + RSPDPL0 + TSS项大小 * 0],0x10000;内核的栈地址起始

;https://f.osdev.org/viewtopic.php?p=63014 https://www.yanfukun.com/read/ospinciple/gdtldttss
mov rax,TSS表起始 + TSS项大小 * 0;TSS结构体的起始地址
mov word[TSS指针表起始 + initialize起始 + 0],TSS项大小 - 1;长度 - 1以忽略后1字节，因为计算机是从0开始计数的
mov [TSS指针表起始 + initialize起始 + 2],ax
shr rax,16;把EAX高位移下来
mov [TSS指针表起始 + initialize起始 + 4],al
mov	byte[TSS指针表起始 + initialize起始 + 5],10001001b;P，DPL，0，Type
mov byte[TSS指针表起始 + initialize起始 + 6],0;段属性和段长度
mov byte[TSS指针表起始 + initialize起始 + 7],ah
shr rax,16;把RAX高位移下来
mov [TSS指针表起始 + initialize起始 + 8],eax
mov dword[TSS指针表起始 + initialize起始 + 12],0;预留

mov r8d,TSS指针表起始 - 全局描述表起始;顺便清空r8d高位
ltr r8w



;构建MemoryManager的内存页表，MemoryManager从2MB物理地址开始共2MB长度，MemoryManager的内存页表从3MB物理地址开始最多1MB长度
;这是p4，PML4E
mov ebx,最小页大小 * 2
mov esi,MemoryManager起始 + 10_0000h;p4，PML4E的地址

创建MemoryManagerFrame的PML4或EPDPTE或PDE页表条目:
mov rdx,cr3
mov edi,ebx;2 * 最小页大小
mov eax,esi
call 映射指定的虚拟地址到物理地址
add eax,最小页大小 + 111b - 1b;p3，PDPTE的地址
add esi,最小页大小;推进到下一页
;or ax,111b;低12位是属性
;cld;正序
stosq
mov cx,最小页大小 / 8 - 1;-1是因为上面已经STOSQ1次了
mov eax,0
cmp esi,MemoryManager起始 + 10_0000h + 最小页大小 * 3
rep stosq
jb 创建MemoryManagerFrame的PML4或EPDPTE或PDE页表条目

;这是p3，PDPTE
;mov esi,MemoryManager起始 + 10_0000h + 最小页大小 * 2

;创建MemoryManagerFrame的PDPTE或PDE页表条目:
;mov rdx,cr3
;mov eax,esi
;mov edi,ebx;2 * 最小页大小
;add esi,最小页大小;推进到下一页
;call 映射指定的虚拟地址到物理地址
;add eax,最小页大小 + 111b - 1b;p2，PDE的地址
;or ax,111b
;stosq
;mov eax,0
;mov cx,最小页大小 / 8 - 1
;rep stosq
;cmp esi,MemoryManager起始 + 10_0000h + 最小页大小 * 3
;jz 创建MemoryManagerFrame的PDPTE或PDE页表条目

;这是p2，PDE
;mov eax,MemoryManager起始 + 10_0000h + 最小页大小 * 3
;mov rdx,cr3
;mov edi,ebx;2 * 最小页大小
;call 映射指定的虚拟地址到物理地址
;add eax,最小页大小 + 111b - 1b;p1，PTE的地址
;or ax,111b
;stosq
;mov eax,0
;mov cx,最小页大小 / 8 - 1;-1是因为上面已经STOSQ1次了
;rep stosq

;这是p1，PTE
mov rdx,cr3
mov eax,esi
mov edi,ebx;2 * 最小页大小
call 映射指定的虚拟地址到物理地址
mov qword[edi],最小页大小 * 2 + 111b;物理地址的位置;映射到调度中心的跳板代码
mov eax,MemoryManager起始 + 最小页大小 + 111b;MemoryManagerFrame物理内存的地址
;or ax,111b
add edi,8
mov cx,20_0000h / 最小页大小 - 1;共映射2MB大小的内存，- 1是因为上面已经STOSQ1次了

构建内存管理进程的物理地址条目:
 stosq
 add eax,最小页大小
loop 构建内存管理进程的物理地址条目



;当表内中间的1项或多项条目释放后会产生空洞，需要移动内容来覆盖空洞，如果频繁移动会影响性能，我想可以新建另一个表来保存这些空洞的位置，下次写入表就直接往这些空洞里写，满一页合并这些内容以释放内存页
mov rbx,cr3;第一个进程就是本进程
mov [进程控制表起始 + 进程控制块大小 * 1 + 进程页表指针],ebx
mov dword[进程控制表起始 + 进程控制块大小 * 2 + 进程页表指针],MemoryManager起始 + 10_0000h

lea edx,[r8d - (TSS指针表起始 - 全局描述表起始)];使用处理器核心序号乘以进程控制块大小
shr r8d,2; ÷ 4
shr edx,1; ÷ 2
lea edx,[edx + r8d - (TSS指针表起始 - 全局描述表起始) / 4]
;shl edx,3; × 128
mov [处理器状态表起始 + edx + 处理器栈指针],esp
mov dword[处理器状态表起始 + edx + 正在运行的进程页表指针],MemoryManager起始 + 100000h

mov byte[系统调用表起始 + 系统调用项大小 * 1 + 系统调用项属性],1;进程属性
mov [系统调用表起始 + 系统调用项大小 * 1 + 系统调用进程页表指针],rax
mov qword[系统调用表起始 + 系统调用项大小 * 1 + 系统调用代码指针],获取一个空闲内存条目 + initialize起始;代码指针RiP

mov byte[系统调用表起始 + 系统调用项大小 * 2 + 系统调用项属性],1;进程属性
mov [系统调用表起始 + 系统调用项大小 * 2 + 系统调用进程页表指针],rax
mov qword[系统调用表起始 + 系统调用项大小 * 2 + 系统调用代码指针],获取一个可回收的ACPi内存条目 + initialize起始;代码指针RiP

mov byte[系统调用表起始 + 系统调用项大小 * 3 + 系统调用项属性],1;进程属性
mov [系统调用表起始 + 系统调用项大小 * 3 + 系统调用进程页表指针],rax
mov qword[系统调用表起始 + 系统调用项大小 * 3 + 系统调用代码指针],读取处理器核心数量 + initialize起始;代码指针RiP

mov byte[系统调用表起始 + 系统调用项大小 * 4 + 系统调用项属性],1;进程属性
mov [系统调用表起始 + 系统调用项大小 * 4 + 系统调用进程页表指针],rax
mov qword[系统调用表起始 + 系统调用项大小 * 4 + 系统调用代码指针],获取一个可回收的ACPi内存条目 + initialize起始;代码指针RiP

mov byte[系统调用表起始 + 系统调用项大小 * 6 + 系统调用项属性],1;进程属性
mov dword[系统调用表起始 + 系统调用项大小 * 6 + 系统调用进程页表指针],0
mov qword[系统调用表起始 + 系统调用项大小 * 6 + 系统调用代码指针],0;代码指针RiP

;mov dword[系统调用表末尾 + initialize起始],系统调用项大小 * 1
mov byte[系统调用项数量 + initialize起始],1 + 6



mov [进程控制块起始 + 进程页表指针 + 进程控制块大小 * 1],rbx

mov qword[线程控制块起始 + RiP寄存器 + 线程控制块大小 * 2],4096


;第1个进程控制块默认是调度中心的
;每个进程最多8个线程



;如何管理释放后的线程表，必须要兼容多核操作
;如果把线程统一管理则只需要一张空闲块表，如果把线程分开到进程管理则需要每一个进程一张空闲块表
;现在创建新线程，先要读取pcbAndtnulb
;好的现在使用一个进程分开保存线程
;每个核心都有一个固定的线程控制块



;mov qword[edi + 1],rax;调度中心的页表指针

;mov [edi - 8 * 2],rax;调度中心进程控制表指针


;mov qword[edi + 1],rbx;内存管理的页表指针
;mov eax,edi
;sub eax,[线程控制表起始 + initialize起始]
;mov [edi - 1 - 8 * 4 - 8],rax;内存管理进程控制表指针
;add edi,1 + 8 * 4
;mov [进程控制表结束 + initialize起始],edi


;add edi,(8 * 17 + 8) * 10
;mov [t线程控制表起始 + initialize起始],edi





;https://zhuanlan.zhihu.com/p/590066420 https://wiki.osdev.org/Segment_Selector https://github.com/dreamportdev/Osdev-Notes/blob/master/06_Userspace/02_Switching_Modes.md
;CPU为什么不直接使用描述符内的DPL，而是新增了RPL，历史遗留问题，我用了一晚上的时间才发现这问题
;我的理解是段描述符只标识了这个段的访问权限，其他进程有自己特权级和权限，当其他进程访问这个段时就需要他的特权级来跟此段的特权级判断以确认是否能访问这个段
; SS（用户态栈段选择子）。
; RSP（用户态栈指针）。
; RFLAGS（用户态标志寄存器）。
; CS（用户态代码段选择子）。
; RIP（用户态返回地址）。
;push qword R3DATA - 全局描述表起始 + 3
;push qword 0x7c000
;pushfq
;push qword R3CODE - 全局描述表起始 + 3
;push qword sszzss + initialize起始
;iretq
;sszzss:
;nop
;push ax
;int 6
;ud2
;jmp $



;jmp $

;mov word[实模式代码的位置+initialize起始],fpfs
;jmp 切换到实模式










pop ax
cmp al,1
mov r11d,ebx;保留EBX
ja 没有RSDP

pop rsi
jb 有64位的RSDP

jmp 有64位的RSDP;有32位的RSDP

RSDT或XSDT表头错误:
mov ah,2

没有RSDP:
mov al,0;没有压栈任何参数
jmp RSDP处理完成

有64位的RSDP:
mov rax,rsi
mov rbx,2 * 最小页大小
mov rdx,cr3
and esi,1111_11111111b;保留ESi低12位，因为这是物理偏移地址
call 映射指定的虚拟地址到物理地址
cmp dword[2 * 最小页大小 + esi],'XSDT'
jnz RSDT或XSDT表头错误

mov ecx,[2 * 最小页大小 + esi + 4];获取XSDT的长度
lea r8d,[2 * 最小页大小 + esi + ecx - 36]
sub ecx,36;XSDT总长度-属性描述头=条目地址表长度
add esi,2 * 最小页大小 + 36;保存所有的表地址
mov edi,ebp;EBP里保存的是缓冲区内空闲地址起始
sub r8d,3 * 最小页大小;计算是否超过了缓冲区的大小
jbe 复制所有的XSDT条目

sub cx,r8w;减去超出缓冲区的部分长度
sub r8w,cx;减去即将被使用的长度
rep movsb;复制一部分XSDT条目
;mov eax,2 * 最小页大小;顺便清空RAX高位
add rax,最小页大小 - 1b;推进到下1页物理地址
mov rdx,cr3
call 映射指定的虚拟地址到物理地址
mov cx,r8w

复制所有的XSDT条目:
rep movsb
mov esi,ebp
mov r8d,edi;保留EDi

读取ACPi表头字符:
 mov r9,[esi]
 mov rax,r9
 mov rdx,cr3
 and r9d,1111_11111111b;只保留R9D低12位，因为这是物理偏移地址
 mov r10d,最小页大小 - 4;顺便清空R10D高位
 call 映射指定的虚拟地址到物理地址
 sub r10w,r9w
 jae ACPi表头字符串没有跨越内存页边界

    读取部分ACPi表头字符:
     mov r12b,[r9d + 2 * 最小页大小]
     inc r9w
     shl r12d,8;把字符移上去，最多4个字符占1个32位寄存器
     cmp r9w,最小页大小
    jnz 读取部分ACPi表头字符

 add rax,最小页大小 - 1b;推进到下1页物理地址
 mov rdx,cr3
 mov r9d,ebx
 call 映射指定的虚拟地址到物理地址

    mov ecx,r10d

    读取剩余部分ACPi表头字符:
     mov r12b,[r9d + 2 * 最小页大小]
     inc r9w
     shl r12d,8;把字符移上去，总共4个字符
    loop 读取剩余部分ACPi表头字符

 jmp 保存ACPi表头字符串

 ACPi表头字符串没有跨越内存页边界:
 mov r12d,[2 * 最小页大小 + r9d];转存ACPi表头的字符

 保存ACPi表头字符串:
 mov [edi],r12d
 add esi,8;推进到下1个ACPi条目，1个条目就是一个指针占8个字节
 add edi,4;4个字符占1个字符串槽位
 cmp esi,r8d
jnz 读取ACPi表头字符

push rbp
push rdi
push r8

ACPi表转储函数栈帧大小 equ ACPi地址表起始 + 8
ACPi地址表结束 equ ACPi字符串表起始
ACPi地址表起始 equ ACPi字符串表结束 + 8
ACPi字符串表结束 equ ACPi字符串表起始 + 8
ACPi字符串表起始 equ 0

在ACPi字符串表里搜索APiC条目:
 cmp dword[esi],'APIC';搜索MADT，为什么MADT会叫APIC
 jz 搜索到字符串APiC

 add esi,4;推进到下1个字符串
 cmp esi,edi
jnz 在ACPi字符串表里搜索APiC条目

mov al,1
mov ah,ACPi表转储函数栈帧大小
jmp RSDP处理完成

搜索到字符串APiC:
sub esi,r8d
shl si,1; × 2
;mov eax,2 * 最小页大小;顺便清空RAX高位
mov rsi,[esi + ebp];换一下顺序可以避免BP加立即数的额外占用mov rsi,[ebp + esi];读取MADT的地址
mov rdx,cr3
mov rax,rsi
and esi,1111_11111111b;只保留RSi低12位，因为这是物理偏移地址
call 映射指定的虚拟地址到物理地址
add si,2 * 最小页大小
mov ecx,[esi + 4]
lea ebp,[esi + ecx]
mov r8d,edi;保留EDi
sub bp,2 * 最小页大小 + 最小页大小
jbe 复制全部MADT

sub cx,bp;减去超出缓冲区的部分长度

复制MADT超出缓冲区的部分:
 sub bp,cx;减去即将被使用的长度
 jbe 复制剩余部分MADT

 rep movsb
 ;mov eax,2 * 最小页大小;顺便清空RAX高位
 add rbx,最小页大小
 mov rcx,cr3
 call 映射指定的虚拟地址到物理地址
 mov cx,最小页大小
 ;mov eax,2 * 最小页大小;顺便清空RAX高位
 add rbx,最小页大小
 mov rcx,cr3
 call 映射指定的虚拟地址到物理地址
 mov si,ax
jmp 复制MADT超出缓冲区的部分

复制剩余部分MADT:
mov cx,bp

复制全部MADT:
rep movsb
push rdi
push r8

MADT复制函数栈帧大小 equ MADT结束地址 + 8
MADT结束地址 equ MADT起始地址 + 8
MADT起始地址 equ 0


;https://uefi.org/htmlspecs/ACPI_Spec_6_4_html/05_ACPI_Software_Programming_Model/ACPI_Software_Programming_Model.html?highlight=madt#multiple-apic-description-table-madt https://wiki.osdev.org/MADT
;https://wiki.osdev.org/MP_Specification
add r8d,44;跳过MADT头
mov eax,0
mov bx,ax;处理器数量计数

遍历MADT:
 cmp byte[r8d],0
 mov al,byte[r8d + 1]
 jnz 不是处理器APiC条目

 test byte[r8d + 4],1b
 jnz 该处理器已启用

 test byte[r8d + 4],10b
 jz 不是处理器APiC条目;该处理器不能手动启用

 该处理器已启用:
 inc bx;处理器数量加1

 不是处理器APiC条目:
 add r8d,eax
 cmp r8d,edi
jnz 遍历MADT

mov [处理器核心数量 + initialize起始],bx
mov al,ACPi表转储函数栈帧大小 + MADT复制函数栈帧大小 + ACPi表保存状态函数栈帧大小
mov ah,0

RSDP处理完成:
push ax;AH寄存器保存ACPi表的状态，2是没有任何表，1是只有APiC表，0是有APiC表也有MADT

ACPi表保存状态函数栈帧大小 equ ACPi表保存状态 + 1
ACPi表保存状态 equ 已压栈的ACPi表指针数量 + 1
已压栈的ACPi表指针数量 equ 0


mov rax,cr3
mov qword[1 * 最小页大小 + 最小页大小 - 24],最小页大小
mov [1 * 最小页大小 + 最小页大小 - 16],rax;调度中心的CR3
mov qword[1 * 最小页大小 + 最小页大小 - 8],1;进程序号



mov [处理器状态表起始 + ecx + 处理器栈指针],esp





;复制跳转数据
mov cl,调度中心跳转头结束 - 调度中心跳转头起始
mov esi,调度中心跳转头起始 + initialize起始
mov edi,0 * 最小页大小
rep movsb
mov al,0;清零此段
mov cl,中断描述符表起始 - 切换页表 - (调度中心跳转头结束 - 调度中心跳转头起始)
rep stosb
mov cx,跳板结束 - 中断描述符表起始
mov esi,中断描述符表起始 + initialize起始
rep movsb
mov cx,跳板结束 - 跳板起始
mov esi,跳板起始 + initialize起始
mov edi,0 + 最小页大小
rep movsb

mov ecx,0 + 最小页大小
mov esp,0 + 最小页大小 - 40
mov r11d,MemoryManager起始 + 10_0000h;内存管理进程的CR3
jmp initialize起始 - initialize起始 - initialize起始









mov esi,[esp]
mov ecx,[esp + 4]
mov edi,进程控制表结束 + initialize起始

循环处理内存布局项表:
cmp dword[esi + 16],1;判断内存项类型是否为空闲
jnz 推进到下一个内存项

movsq
movsq
sub esi,16;消除上面两个movsq推动的esi然后由下面的add esi,20统一推动以配合从别处跳转来的指令

推进到下一个内存项:
add esi,20
cmp ecx,esi
jnz 循环处理内存布局项表










;https://f.osdev.org/viewtopic.php?f=1&t=20445&start=0
mov word[实模式代码的位置+initialize起始],fpfs
jmp 切换到实模式









;如果是发生中断但也是要进入系统调用入口，可是RAX并未被保存
;可以根据SS段寄存器的值，判断到如果是个固有的值则表示从中断进来需要将一些值复制到线程控制块，因此内核栈必须要跟调度中心共享内存，因为进入进程需要修改R11寄存器所以进入进程后也判断固有值，如果是中断栈还需要从栈里还原用户的R11
;如果出错则发生中断的进程将会损坏






保存线程上下文:;这是平面系统调用条目，相当于使用一个表索引一切
;我需要将所有寄存器存入线程控制块
;将会修改R11寄存器
;输入需要获取当前处理器核心的编号
;输出R11当前处理器核心的编号
mov cx,ss
cmp cx,0
;jz $
;jmp $
str r11d;读取TSS项序号顺便清空R11高位


;将会修改RAX，RCX寄存器
;输入AX系统调用号，R11进程序号，传递参数RBX，RDX，RSi，RDi，RBP，R8，R9，R10，R12，R13，R14，R15，R16，R17，R18
;输出R11保存了RAX的原始值
跳转到系统调用项:
lea ecx,[r11d - (TSS指针表起始 - 全局描述表起始)];使用处理器核心序号乘以进程控制块大小
shr r11d,2; ÷ 4
shr ecx,1; ÷ 2
lea ecx,[ecx + r11d - (TSS指针表起始 - 全局描述表起始) / 4]
xchg esp,[处理器状态表起始 + ecx + 处理器栈指针]


mov r11,rax;保留RAX
cmp al,[系统调用项数量 + initialize起始];系统调用表结束 - 系统调用表起始 / 8
jae 输入的系统调用号大于系统调用项数量;大于等于则跳转

movzx eax,al
movzx ecx,al;清空ECX及RCX高位
shl eax,4;×16
add eax,ecx;×1
movzx ecx,byte[系统调用表起始 + 系统调用项属性 + eax];系统调用条目的状态及属性
jmp [调用状态跳转表起始 + initialize起始 + ecx * 8]

空闲的调用:
jmp $
jmp 切换到实模式

nnllnnl:
xchg rax,rax
jmp [系统调用表起始 + 系统调用代码指针 + eax]

jmp $




一般的调用:
jmp $
mov rcx,[eax + 1];CR3
mov r11,[eax + 1 + 8];RiP
jmp initialize起始-initialize起始-initialize起始


挂起的调用:
jmp $


失效的调用:
jmp $



;将会修改EAX寄存器
;输入
;无输出
调度中心的不常用的调用:;不必修改页表
cmp bl,1
ja $

movzx ebx,bl
jmp [调度中心不常用的调用表起始 + initialize起始 + ebx * 8]




读取处理器核心数量:
movzx ebx,word[处理器核心数量 + initialize起始]

str ecx;读取TSS项序号顺便清空RCX高位
lea r11d,[ecx - (TSS指针表起始 - 全局描述表起始)];使用处理器核心序号乘以进程控制块大小
shr ecx,2; ÷ 4
shr r11d,1; ÷ 2
lea ecx,[ecx + r11d - (TSS指针表起始 - 全局描述表起始) / 4]
;shl r11d,3; × 128
xchg esp,[处理器状态表起始 + ecx + 处理器栈指针]
mov r11d,[处理器状态表起始 + ecx + 正在运行的进程页表指针]
jmp 跳转到进程








;将会修改AX，EBX，RCX，R11寄存器
;输入BX系统调用号，RDX进程页表，RSi进程调用入口点，R11进程序号
;输出AX返回值
修改系统调用表:
movzx ebx,bx;清空高位
mov r11d,ebx
shl r11d,4; × 16
lea ebx,[r11d + 系统调用表起始]; × 1 = × 17

cmp byte[ebx + 系统调用项属性],0 - 1;检测进程控制块是否可用
jz $

ltr cx
sub cx,全局描述表结束 - 全局描述表起始
shr cx,4; ÷ 16
movzx ecx,cx;清空高位
add ecx,处理器状态表起始

mov r11d,[ecx+ 正在运行的线程信息块指针]
mov r11d,[r11d + 进程页表指针]

mov [ebx + 系统调用进程页表指针],r11
mov [ebx+ 系统调用代码指针],rdx
mov byte[ebx + 系统调用项属性],2;设置本调用项状态
mov bx,0;系统调用返回值

mov ax,0;调度中心调用号
mov r11d,0
jmp initialize起始 - initialize起始 - initialize起始





输入的系统调用号大于系统调用项数量:
mov bx,1
nop
jmp $



;将会修改R11寄存器
;输入BL需要的空闲内存段的条目序号
;输出RDX，RSi
获取一个可回收的ACPi内存条目:
mov ecx,可回收的ACPi内存表起始
jmp 读取一个指定类型的内存条目


;将会修改R11寄存器
;输入BL需要的空闲内存段的条目序号
;输出BL递增到下一个空闲内存段的条目序号，如果BL被设为0则表示已到达空闲内存表末尾所有空闲内存条目均已获取完毕，RDX空闲的内存段起始地址，RSi空闲的内段存长度
获取一个空闲内存条目:
mov ecx,0

读取一个指定类型的内存条目:
add cl,[esp + 已压栈的ACPi表指针数量]
inc bl;预先推进到下一个条目
movzx esi,bl
shl si,4; × 16
add si,[esp + ecx + 已排序的空闲内存表起始]
jc 要读取的内存条目序号已超过空闲内存表的大小;如果发生了溢出则表示输入的条目序号过大

cmp si,[esp + ecx + 已排序的空闲内存表结束]
jb 要读取的内存条目仍在空闲内存表内

要读取的内存条目序号已超过空闲内存表的大小:
mov ax,[esp + ecx + 已排序的空闲内存表结束]
mov bl,0;把要获取的条目序号设为0以表示结束
cmp ax,[esp + ecx + 已排序的空闲内存表起始];如果结束地址跟起始地址重合则表示表没有条目
mov esi,0;把可回收的ACPi内存段长度设为0以表示没有可回收的ACPi内存
jz 没有可回收的ACPi内存

mov si,ax

要读取的内存条目仍在空闲内存表内:
mov rdx,[esi + initialize起始 - 8 * 2];-8*2以抵消上面的预推进到下一个条目
mov rsi,[esi + initialize起始 - 8 * 2 + 8]

没有可回收的ACPi内存:
str ecx;读取TSS项序号顺便清空RCX高位
lea r11d,[ecx - (TSS指针表起始 - 全局描述表起始)];使用处理器核心序号乘以进程控制块大小
shr ecx,2; ÷ 4
shr r11d,1; ÷ 2
lea ecx,[ecx + r11d - (TSS指针表起始 - 全局描述表起始) / 4]
;shl r11d,3; × 128
xchg esp,[处理器状态表起始 + ecx + 处理器栈指针]
nop
mov r11d,[处理器状态表起始 + ecx + 正在运行的进程页表指针]
jmp 跳转到进程








;我需要为每个处理核心准备一个线程信息块吗？
;不需要，因为线程信息块主要是用于保存强制线程切换的上下文，这里没有强制切换所以不需要线程信息块
;线程信息块还会用于保存线程优先级等信息还有用于传递数据














;我需要使用共享内表来保存共享内存的状态吗
;我想我需要一个表来保存系统调用时的共享内存起始指针，用于传递参数
;然后其他的东西我不需要保存，让应用程序来自行管理自己的内存，因为共享内存跟普通内存没有太大区别，我只需要记录共享次数来决定是否释放即可
;


;申请共用内存，向目标程序申请共用内存，申请一块未申请过的内存然后向程序请求他的指定位置进行共用

创建共享内存块:
nop

jmp $












;二分查找树
;平衡二叉树


;
;
;
;虽然在这里每层页表的名字都被简化了，但在处理器上每层页表都有自己的名字和故事
;rol指令把最高bit移入最低bit并复制1份进CF标志位

;https://zhuanlan.zhihu.com/p/652983618 https://wiki.osdev.org/User:Foliagecanine/Paging_in_Long_Mode
;将会修改RAX，RBX，RCX寄存器
;输入RAX内存映射表物理地址起始，RBX虚拟地址
;输出RAX物理地址
VMMU:;手动实现MMU
mov ecx,0;清空RCX寄存器
;第1层页表
rol rbx,16 + 9;把第1次需要的9位移下来
and ax,1111_0000_00000000b;清空AX低12位
mov cx,bx
and ch,0000_0001b;清空不需要的位因为页表内寻址只需要9位
mov rax,[rax + rcx * 8]
;test al,0;检查P存在位
;jz $

;test al,1000_0000b;检查PS页大小位
;jz $

;第2层页表
and ax,1111_0000_00000000b;清空AX低12位
rol rbx,9;把第2次需要的9位移下来
mov cx,bx
and ch,0000_0001b;清空不需要的位因为页表内寻址只需要9位
mov rax,[rax + rcx * 8]
;test al,0;检查P存在位
;jz $

test al,1000_0000b;检查PS页大小位
jnz $

;第3层页表
and ax,1111_0000_00000000b;清空AX低12位
rol rbx,9;把第3次需要的9位移下来
mov cx,bx
and ch,0000_0001b;清空不需要的位因为页表内寻址只需要9位
mov rax,[rax + rcx * 8]
;test al,0;检查P存在位
;jz $

test al,1000_0000b;检查PS页大小位
jnz $

;第4层页表
and ax,1111_0000_00000000b;清空AX低12位
rol rbx,9;把第4次需要的9位移下来
mov cx,bx
and ch,0000_0001b;清空不需要的位因为页表内寻址只需要9位
mov rax,[rax + rcx * 8]
;test al,0;检查P存在位
;jz $

test al,1000_0000b;检查PS页大小位
jnz $

and ax,1111_0000_00000000b;清空AX低12位
rol rbx,12;把第5次需要的12位移下来
and bx,0000_1111_11111111b;只保留BX低12位
add ax,bx;把BX里的12位插进AX里
ret



;将会修改AX，CX，RDX寄存器
;输入RAX你想要映射到的物理物理地址，RBX你想要映射到的虚拟地址，RDX内存映射表的起始地址
;输出AX第1位被置1，第2位到11位被清0
映射指定的虚拟地址到物理地址:
;and dx,1111_0000_00000000b;清空CX低12位，因为这是内存映射表的属性位
;mov ecx,0
rol rbx,9 + 16;把第1次需要的9位移下来
movzx ecx,bx
and ch,0000_0001b;清空高出来的位因为页表内寻址只需要9位
mov rdx,[rdx + rcx * 8]

rol rbx,9;把第2次需要的9位移下来
and dx,1111_0000_00000000b;清空DX低12位，因为这是内存映射表的属性位
mov cx,bx
and ch,0000_0001b;清空高出来的位因为页表内寻址只需要9位
mov rdx,[rdx + rcx * 8]

rol rbx,9;把第3次需要的9位移下来
and dx,1111_0000_00000000b;清空DX低12位，因为这是内存映射表的属性位
mov cx,bx
and ch,0000_0001b;清空高出来的位因为页表内寻址只需要9位
mov rdx,[rdx + rcx * 8]

rol rbx,9;把第4次需要的9位移下来
and dx,1111_0000_00000000b;清空CX低12位，因为这是内存映射表的属性位
mov cx,bx
mov al,1;此位表示目标内存页存在
and ah,1111_0000b;清空AX低12位，这些都是属性位
and ch,0000_0001b;清空高出来的位因为页表内寻址只需要9位
ror rbx,9 * 4 + 16;把寻址页表时移下来的位重新移上去
mov [rdx + rcx * 8],rax
invlpg [rbx];清空这个虚拟地址的LTB条目
ret












;将会修改RCX寄存器
;输入RCX进程序号
;输出RCX页表指针
转到进程:
shl ecx,3;×8
add ecx,[进程控制项指针表起始+initialize起始]
mov rcx,[ecx]
cmp rcx,0 - 1;进程控制项是否可用
jz $

;add ecx,[线程控制表起始+initialize起始]
mov ecx,[ecx+1];读取页表指针
jmp initialize起始 - initialize起始 - initialize起始






切换上下文并跳转到进程:



;将会修改RAX，RCX，R11寄存器
;输入RAX返回值，RDX返回地址，R11进程序号
;传递参数RAX，RBX，RDX，RSi，RDi，RBP，R8，R9，R10，R12，R13，R14，R15，R16，R17，R18
跳转到进程:
系统调用返回:
;shl r11d,3;×8
;add r11d,[进程控制项指针表起始 + initialize起始]
;mov r11,[r11d]
;cmp rcx,0 - 1;进程控制项是否可用
;jz $

;add ecx,[线程控制表起始 + initialize起始]
;mov ecx,[ecx + 1];读取页表指针
;mov ax,bx;返回值
;mov r11,rdx;返回地址
mov ecx,0
jmp initialize起始 - initialize起始 - initialize起始










;
;
;
;
pushaq:;Push All ，Qword
将大部分用户寄存器保存到线程控制块:;
pushfq
push qword 0
push r15
push r14
push r13
push r12
push r11
push r10
push r9
push r8
push rsp
push rbp
push rdi
push rsi
push rdx
push rcx
push rbx
push rax
ret










bits 16
fpfs:
mov ax,TSS指针表起始 - 全局描述表起始
ltr ax

mov si,字符串_eax0e820hint15hisnotsupported
call 实模式打印
jmp $



























;输入RCX，R11
bits 64
调度中心跳转头起始:
mov cr3,r11
mov r11d,保存线程上下文 + initialize起始;跳转到系统调用项函数的指针-initialize起始;[系统调用入口点的指针 - 调度中心跳转头起始];调度处理代码指针的指针
jmp r11
调度中心跳转头结束:


跳板起始:
;跳转入口
;注意这不是内核而是进入调度中心的跳转头
;由于硬件限制我们必须要这个
;我想让处理器制造商增加一些直接进入调度中心的指令你觉得这可能吗
;@ychen

;内存布局
;0h~1000;Kernel.Bin


;org 0
;bits 64
;将会修改RiP，CR3寄存器
;输入R11=RiP
;无输出
切换页表:
mov cr3,r11


;从外部切换页表后会来到此处
pop r11
pushfq;不要修改别人的标志寄存器
cmp rcx,0;如果不为零则表示进入用户代码
jz 不使用外部传入的返回地址

mov [rsp + 16],rcx;替换为外部传入的返回地址

不使用外部传入的返回地址:
popfq
pop rcx
ret


;不会修改寄存器
;输入压栈返回地址
;输出RCX下一条指令的位置，R11D调度中心的CR3
系统调用入口:
cli;关中断
push rcx
mov rcx,[rsp + 8]
push r11
mov r11d,[最小页大小 -16];调度中心的CR3
jmp 切换页表


;https://wiki.osdev.org/Interrupt_Descriptor_Table
中断描述符表起始:;Interrupt Descriptor Table
dw 除法错误 - 段地址乘数;int0处理代码位置的低16位
dw —64位代码段 - 全局描述表起始;段选择子
dw 8e00h;属性
dw 段地址乘数;int0处理代码位置的中16位
dd 0;int0处理代码位置的高32位
dd 0;填充0

dw 0;int1处理代码位置的低16位
dw —64位代码段 - 全局描述表起始;段选择子
dw 8e00h;属性
dw 0;int1处理代码位置的中16位
dd 0;int1处理代码位置的高32位
dd 0;填充0

dw 0;int2处理代码位置的低16位
dw —64位代码段 - 全局描述表起始;段选择子
dw 8e00h;属性
dw 0;int2处理代码位置的中16位
dd 0;int2中断处理代码位置的高32位
dd 0;填充0

dw 0;int3处理代码位置的低16位
dw —64位代码段 - 全局描述表起始;段选择子
dw 8e00h;属性
dw 0;int3处理代码位置的中16位
dd 0;int0处理代码位置的高32位
dd 0;填充0

dw 0;int4处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int4处理代码位置的中16位
dd 0;int4处理代码位置的高32位
dd 0;填充0

dw 0;int5处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int5处理代码位置的中16位
dd 0;int5处理代码位置的高32位
dd 0;填充0

dw 未定义的操作码 - 16;int6处理代码位置的低16位
dw —64位代码段 - 全局描述表起始;段选择子
dw 08e00h;属性
dw 段地址乘数;int6处理代码位置的中16位
dd 0;int6处理代码位置的高32位
dd 0;填充0

dw 0;int7处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int7处理代码位置的中16位
dd 0;int7处理代码位置的高32位
dd 0;填充0

dw 双重错误;int8处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int8处理代码位置的中16位
dd 0;int8处理代码位置的高32位
dd 0;填充0

dw 0;int9处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int9处理代码位置的中16位
dd 0;int9处理代码位置的高32位
dd 0;填充0

dw 无效的TSS段;int10处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 段地址乘数;int10处理代码位置的中16位
dd 0;int10处理代码位置的高32位
dd 0;填充0

dw 段不存在 - 16;int11处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 段地址乘数;int11处理代码位置的中16位
dd 0;int11处理代码位置的高32位
dd 0;填充0

dw 栈段故障 - 16;int12处理代码位置的低16位
dw 16;段选择子
dw 0ee00h;属性
dw 16;int12处理代码位置的中16位
dd 0;int12处理代码位置的高32位
dd 0;填充0

dw 一般性保护错误;int13处理代码位置的低16位
dw —64位代码段 - 全局描述表起始;段选择子
dw 8e00h;属性
dw 段地址乘数;int13处理代码位置的中16位
dd 0;int13处理代码位置的高32位
dd 0;填充0

dw 页错误;int14处理代码位置的低16位
dw —64位代码段 - 全局描述表起始;段选择子
dw 0ee00h;属性
dw 段地址乘数;int14处理代码位置的中16位
dd 0;int4处理代码位置的高32位
dd 0;填充0

dw 0;int15处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int15处理代码位置的中16位
dd 0;int15处理代码位置的高32位
dd 0;填充0

dw 0;int16处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int16中断处理代码位置的中16位
dd 0;int16处理代码位置的高32位
dd 0;填充0

dw 0;int17处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int17处理代码位置的中16位
dd 0;int17处理代码位置的高32位
dd 0;填充0

dw 0;int18处理代码位置的低16位
dw 0;段选择子
dw 0;属性
dw 0;int18处理代码位置的中16位
dd 0;int18处理代码位置的高32位
dd 0;填充0

dw 0;int19处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int19处理代码位置的中16位
dd 0;int19处理代码位置的高32位
dd 0;填充0

dw 0;int20处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int20处理代码位置的中16位
dd 0;int20处理代码位置的高32位
dd 0;填充0

dw 0;int21处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int21处理代码位置的中16位
dd 0;int21处理代码位置的高32位
dd 0;填充0

dw 0;int22处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int22处理代码位置的中16位
dd 0;int22处理代码位置的高32位
dd 0;填充0

dw 0;int23处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int23处理代码位置的中16位
dd 0;int23处理代码位置的高32位
dd 0;填充0

dw 0;int24处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int24处理代码位置的中16位
dd 0;int24处理代码位置的高32位
dd 0;填充0

dw 0;int25处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int25处理代码位置的中16位
dd 0;int25处理代码位置的高32位
dd 0;填充0

dw 0;int26处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int26处理代码位置的中16位
dd 0;int26处理代码位置的高32位
dd 0;填充0

dw 0;int27处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int27处理代码位置的中16位
dd 0;int27处理代码位置的高32位
dd 0;填充0

dw 0;int28处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int28处理代码位置的中16位
dd 0;int28处理代码位置的高32位
dd 0;填充0

dw 0;int29处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int29处理代码位置的中16位
dd 0;int29处理代码位置的高32位
dd 0;填充0

dw 0;int30处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int30处理代码位置的中16位
dd 0;int30处理代码位置的高32位
dd 0;填充0

dw 0;int31处理代码位置的低16位
dw 16;段选择子
dw 8e00h;属性
dw 0;int31处理代码位置的中16位
dd 0;int处理代码位置的高32位
dd 0;填充0
中断描述符表结束:


除法错误:;#DE
mov eax,8
;jmp 调度中心_系统调用

未定义的操作码:;#UD
mov eax,9
jmp 系统调用入口

双重错误:;#DF
mov eax,10
jmp 系统调用入口

无效的TSS段:;#TS
mov eax,11
jmp 系统调用入口

段不存在:;#NP
mov eax,12
jmp 系统调用入口

栈段故障:;#SS
mov eax,13
jmp 系统调用入口

一般性保护错误:;#GP
mov eax,14
jmp 系统调用入口

页错误:;#PF
mov eax,15
jmp 系统调用入口
跳板结束:


;处理64位的错误中断
bits 64
int0:
mov si,字符串_除法错误
jmp 打印处理器的异常

int6:
mov si,字符串_未定义的操作码
jmp 打印处理器的异常

int8:
mov si,字符串_双重错误
jmp 打印处理器的异常

int10:
mov si,字符串_无效的TSS段
jmp 打印处理器的异常

int11:
mov si,字符串_段不存在
jmp 打印处理器的异常

int12:
mov si,字符串_栈段故障
jmp $;打印处理器的异常

int13:
mov si,字符串_一般性保护错误
jmp 打印处理器的异常

int14:
mov si,字符串_页错误



打印处理器的异常:
mov word[实模式代码的位置+initialize起始],打印后进入长模式
mov dword[ContinueAddress],切换到实模式后暂停处理器+initialize起始
jmp 切换到实模式

切换到实模式后暂停处理器:
mov word[实模式代码的位置+initialize起始],在实模式暂停处理器
jmp 切换到实模式























bits 16
打印后进入长模式:
call 实模式打印
jmp 切换到长模式



不支持CPUiD指令:
mov si,Message_NoCpuidSupport
call 实模式打印
jmp 在实模式暂停处理器

没有MSR寄存器:
mov si,字符串_没有MSR寄存器
jmp 显示字符串后暂停处理器

不支持MCE异常检查:
mov si,字符串_不支持MCE异常检查
jmp 显示字符串后暂停处理器



CPUiD指令不支持0x80000000系列参数:
mov si,字符串_CPUiD指令不支持0x80000000系列参数
jmp 显示字符串后暂停处理器

NoLongMode:
mov si,Message_NoLongMode
call 实模式打印
jmp 在实模式暂停处理器



没有打开路径OSHAL:
没有搜索到文件MemoryManager:
mov cx,bx;保留BX
mov si,字符串_NONE
call 实模式打印
mov si,cx

显示字符串后暂停处理器:
call 实模式打印
jmp 在实模式暂停处理器




;如 ACPI 规范中所述，要查找 ACPI RSDT，请在 EBDA 中查找“RSD PTR”，如果不存在，则每 16 个字节搜索 0e0000h-0fffffh。它包含一个指向偏移量 12 处的 RSDT 的指针

不支持AXe820hint15h函数:
;80h 无效命令 (PC,PCjr)
;cmp ah,86h;不支持 86h 功能 (XT)
mov si,字符串_eax0e820hint15hisnotsupported
call 实模式打印
jmp 在实模式暂停处理器

AXe820hint15h函数发生错误:
mov si,字符串_eax0e820hint15hAnerroroccurred
call 实模式打印
jmp 在实模式暂停处理器

普通的内存布局表内没有条目:
mov si,字符串_普通的内存布局表为空
jmp 显示字符串后暂停处理器

已排序的空闲内存表里没有条目:
mov si,字符串_已排序的空闲内存表里没有条目
jmp 显示字符串后暂停处理器




空闲内存不是从0地址开始:
mov si,字符串_空闲内存不是从0地址开始
jmp 显示字符串后暂停处理器


中断向量表所在的内存空间已被占用:
mov si,字符串_中断向量表所在的内存空间已被占用
jmp 显示字符串后暂停处理器

文件加载器所在的内存空间已被占用:
mov si,字符串_文件加载器所在的内存空间已被占用
jmp 显示字符串后暂停处理器

内核套件初始化程序所在的内存空间已被占用:
mov si,字符串_内核套件初始化程序所在的内存空间已被占用
jmp 显示字符串后暂停处理器






;栈大小已超出了实模式的寻址能力:
;mov si,字符串_栈大小已超出了实模式的寻址能力
;jmp 显示字符串后暂停处理器




;将会修改BX，ECX，ESi，EDi,EBP寄存器
;输入BX空闲内存表起始地址，ESi需要保留的内存起始地址低位，EDi需要保留的内存起始地址高位，EAX需要保留的内存结束地址低位，EDX需要保留的内存结束地址高位，ESP+已排序的空闲内存表，ESP+已排序的空闲内存表结束
;输出FC标志位置1表示要保留的内存空间不存在或已被占用
搜索要保留的内存空间所在的内存段:
 add bx,8 * 2
 cmp bx,[esp + 2 + 已排序的空闲内存表结束]
 jz 没有搜索到要保留的内存空间所在的内存段;已排序的空闲内存表已耗尽

 从空闲内存表中分割和保留内存段:
 mov ecx,[bx];起始地址加上长度，现在EAX+EBP里保存了已排序空闲内存表某段内存的结束地址
 mov ebp,[bx + 4]
 add ecx,[bx + 8]
 adc ebp,[bx + 8 + 4];如果产生了进位则要把进位传递到高32位
 cmp ebp,edx;先判断高位，如果高位已大于需要判断的值则退出循环
 jb 搜索要保留的内存空间所在的内存段;高位小于则不必判断低位了

 ja 这段内存似乎涵盖了要保留的内存空间;只能判断已排序的空闲内存表里的内存段要大于或等于要保留的内存，因为只判断起始地址的话会出现要要保留的内存位于更大的内存段中但也依然大于当前内存段

 cmp ecx,eax
jb 搜索要保留的内存空间所在的内存段;这段内存的结束地址小于要保留的内存，循环以继续搜索

这段内存似乎涵盖了要保留的内存空间:
sub esi,[bx];使用要要留的内存起始地址减去空闲内存段的起始地址将得到剩下的空闲内存段结束地址
sbb edi,[bx + 4]
jb 要保留的内存空间起始部分已被占用

jnz 不检查要保留的内存空间起始地址低位是否为零

cmp esi,0
jz 要保留的内存空间已占据这段内存的起始部分

不检查要保留的内存空间起始地址低位是否为零:
mov [bx + 8],esi
mov [bx + 8 + 4],edi
sub ecx,eax
sbb ebp,edx
jb 要保留的内存空间起始部分已被占用;要保留的内存空间结束部分已被占用

jnz 不检查要保留的内存空间结束地址低位是否为零

cmp ecx,0
jz 要保留的内存空间起始部分已被占用;要保留的内存空间已占据这段内存的结束部分，直接返回

不检查要保留的内存空间结束地址低位是否为零:
mov si,[esp + 2 + 已排序的空闲内存表结束]
push cx;保留CX
mov cx,si
;lea di,[bx + 8 * 2];把前面的空闲条目往更前面挪以空出一个槽位用于保存分割出来的新条目
add bx,8 * 2;指向新空出来的槽位
lea di,[si + 8 * 2];空出一个条目的大小
sub cx,bx
mov [esp + 2 + 2 + 已排序的空闲内存表结束],di
shr cx,2; ÷ 4最大化复制
sub si,4;修正差一错误
sub di,4;修正差一错误
std;倒序复制
rep movsd
cld;恢复正向
pop cx;恢复CX
jmp 跳过下面的再次判断文件加载器是否已覆盖这段内存的结束部分

要保留的内存空间已占据这段内存的起始部分:
sub ecx,eax
sbb ebp,edx
jb 要保留的内存空间起始部分已被占用;要保留的内存空间结束部分已被占用

jnz 跳过下面的再次判断文件加载器是否已覆盖这段内存的结束部分;不检查要保留的内存空间结束地址低位是否为零

cmp ecx,0
jz 移除这个已被完全占据的空闲内存条目;要保留的内存空间已占据这段内存的结束部分

跳过下面的再次判断文件加载器是否已覆盖这段内存的结束部分:;构建一个新的空闲内存条目
mov [bx],eax;内存起始地址低32位
mov [bx + 4],edx;内存起始地址高32位
mov [bx + 8],ecx;内存大小低32
mov [bx + 8 + 4],ebp;内存大小高32
;clc;进位已被上面的SBB指令清除

要保留的内存空间起始部分已被占用:;CF标志位已被SBB指令置1
ret

移除这个已被完全占据的空闲内存条目:
mov si,bx;覆盖这个已经被完全占据的条目
lea di,[bx - 8 * 2];覆盖一个条目的大小
mov cx,[esp + 2 + 已排序的空闲内存表结束]
sub cx,bx
shr cx,2; ÷ 4最大化复制
rep movsd
mov [esp + 2 + 已排序的空闲内存表结束],di
ret

没有搜索到要保留的内存空间所在的内存段:
stc
ret



;将会修改CX，Si，Di,BP寄存器
;ESi需要保留的内存起始地址低位，EDi需要保留的内存起始地址高位，EAX需要保留的内存结束地址低位，EDX需要保留的内存结束地址高位，ESP+可回收的ACPi内存表结束，ESP+已排序的空闲内存表，ESP+已排序的空闲内存表结束
;无输出
记录从空闲内存表分割的内存大小:
mov bp,[esp + 2 + 可回收的ACPi内存表结束]
cmp bp,[esp + 2 + 已排序的空闲内存表起始]
jnz 可回收的ACPi内存表还未跟已排序的空闲内存表重叠

push di
push si

mov cx,[esp + 2 * 3 + 已排序的空闲内存表结束]
mov si,cx
sub cx,[esp + 2 * 3 + 已排序的空闲内存表起始]
lea di,[si + 普通的内存布局项与ACPi的内存布局项之间的间隔] 
shr cx,2; ÷ 4最大化复制
rep movsd
add word[esp + 2 * 3 + 已排序的空闲内存表起始],普通的内存布局项与ACPi的内存布局项之间的间隔
mov [esp + 2 * 3 + 已排序的空闲内存表起始],di

pop si
pop di

可回收的ACPi内存表还未跟已排序的空闲内存表重叠:
sub eax,esi;把需要保留的内存结束地址转换为需要保留的内存长度
sbb edx,edi;需要保留的内存结束地址-需要保留的内存起始地址=需要保留的内存长度
add word[esp + 2 + 可回收的ACPi内存表结束],8 * 2
mov ds:[bp],esi
mov ds:[bp + 4],edi
mov ds:[bp + 8],eax
mov ds:[bp + 8 + 4],edx
ret





























;将会修改EAX，ESP，CS，GDTR，iDTR，CR0寄存器
;无输入
;输出
;https://wiki.osdev.org/Talk:Entering_Long_Mode_Directly
切换到长模式:
mov eax,cr0
or eax,1000000000000000_0000000000000001b;通过同时启用PG分页和PE保护
cli;拒收硬件中断
mov cr0,eax;打开长模式并不意味着代码也会变成64位，他只是打开了长模式所支持的功能，你还需要加载64位代码段他才会按照64位编码进行解析代码，但如果你不打开长模式你就加载不了64位代码段
lgdt cs:[全局描述表指针];设置全局描述符表
jmp dword —64位代码段 - 全局描述表起始 : LongMode + initialize起始

bits 64
LongMode:
;mov eax,ss;顺便清空EAX高位
;shl eax,4; × 16
add esp,initialize起始;eax;加上段地址，转换成无分段的平坦栈形式值
lidt [—64位中断描述符表指针 + initialize起始];我迫切地需要知道发生什么错误
pop ax
movzx eax,ax;清空RAX高位
add eax,initialize起始
push rax
ret;jmp qword[rel + ContinueAddress]



;将会修改EAX，ECX，ESP，CS，iDTR，CR0，CR4寄存器
;无输入
;输出
;https://github.com/reactos/reactos/blob/master/boot/freeldr/freeldr/arch/amd64/entry.S https://documentation.help/Asmc-Macro-Assembler/AB03.htm https://github.com/Zeal-Operating-System/ZealOS/blob/eee210f4379ba3d00b47507f336a158eefb2c993/src/Kernel/KStart64.ZC https://wasm.in/threads/perexod-v-long-mode-i-obratno.29057/ https://board.flatassembler.net/topic.php?p=165470 https://www.codeproject.com/articles/The-Real-Protected-Long-mode-assembly-tutorial-for#comments-section
切换到实模式:
jmp dword far [rel —32位代码指针];NASM编译器不支持jmp fword ptr [mem]这个写法，我先用其他编译器把这个写法编译成二进制文件，然后用ndisasm.exe反编译就得到了NASM所支持的写法

bits 32
—32位代码:;从保护模式切换到实模式
;jmp $;注意 使用ida连接VMware时会在此处丢失单步跟踪，在此处使用jmp $即可解决
jmp —16位代码段 - 全局描述表起始 : 使用16位代码;RealModeEntryPoint

bits 16
RealModeEntryPoint:
mov ecx,0c0000080h;指定EFER MSR
rdmsr
and eax,11111111_11111111_11111110_11111111b;禁用长模式
wrmsr
mov eax,cr4
and eax,11111111_11111111_11111111_01011111b;屏蔽PAE和PGE
mov cr4,eax
mov eax,cr0
and eax,11111111_11111111_11111111_11111110b;禁用保护PE
mov cr0,eax

使用16位代码:;代码位数和处理器模式其实是分开的，也就是说你可以在长模式下使用16位代码
mov eax,cr0
and eax,0111111111111111_1111111111111110b;禁用内存分页和保护
mov cr0,eax
;jmp initialize起始 / 段地址乘数 : InRealMode;清除预取队列并纠正CS

InRealMode:
lidt cs:[中断向量表指针];16位的中断描述符表
mov ax,initialize起始 / 段地址乘数
mov ss,ax
sub esp,initialize起始;减去段地址
pop ax
add sp,8 - 2;sub sp,2;移除压入的返回地址，但保留两个空位用于保存新的返回地址
sub ax,段地址乘数
push ax
sti;接收硬件中断
ret;jmp word[cs : 实模式代码指针]















;将会修改AX，BH，Si寄存器
;输入DS：Si带结束符的字符串位置
;输出
实模式打印:
mov ah,14;0E功能号
mov bh,0;页码
;BL = 前景色（仅限图形模式）
jmp 插入_3

继续实模式的打印:;每个指令都很重要确保它们被正确执行
 int 10h;中断号

 插入_3:
 lodsb;将DS：Si指向的内容放入AL然后Si+1
 cmp al,0
jnz 继续实模式的打印

ret


在实模式暂停处理器:
 cli;关中断会导致有些虚拟机报错
 hlt
jmp short 在实模式暂停处理器


;将会修改EAX，Di寄存器
;输入ES：Di中断描述符的写入位置，EAX中断处理代码的位置，BX段选择子，DX本中断描述符的属性
;输出
;制作_64位模式的中断描述符:
;stosw;中断处理代码位置的低16位
;mov ax,bx;段选择子
;stosw
;mov ax,dx;属性
;stosw
;shr eax,16;移下来
;stosw;中断处理代码位置的中16位
;mov eax,0;EAX已被清空
;stosd;我们没使用到的中断处理代码位置的高32位
;stosd;填充0
;ret

代码结束:



常量起始:

Message_NoCpuidSupport db 13,10,"The system doesn't support CPUiD",0
字符串_没有MSR寄存器 db 13,10,'No MSR register',0
字符串_不支持MCE异常检查 db 13,10,'MCE anomaly checking is not supported',0
字符串_CPUiD指令不支持0x80000000系列参数 db 13,10,'The CPUiD instruction does not support parameters in the 0x80000000 series.',0
Message_NoLongMode db 13,10,'Long mode is not supported',0;ZealOS requires a 64-bit capable processor.
字符串_eax0e820hint15hisnotsupported db 13,10,"BIOS doesn't support Int15h AX = E820h",0
字符串_eax0e820hint15hAnerroroccurred db 13,10,'EAX 0e820h int 15h An error occurred',0
字符串_普通的内存布局表为空 db 13,10,'The normal memory layout table is empty',0
字符串_没有搜索到空闲内存条目 db 13,10,'No free memory entries were found',0
字符串_已排序的空闲内存表里没有条目 db 13,10,'There are no entries in the sorted free memory table.',0

字符串_空闲内存不是从0地址开始 db 13,10,'The obtained memory layout is incorrect,free memory does not start from address 0',0

字符串_中断向量表所在的内存空间已被占用 db 13,10,'The memory space where the interrupt vector table is located has been occupied.',0
字符串_文件加载器所在的内存空间已被占用 db 13,10,'The memory space occupied by the file loader has been used.',0
字符串_内核套件初始化程序所在的内存空间已被占用 db 13,10,'The memory space where the kernel package initializer is located has been occupied.',0


字符串_间隔 db 13
字符串_回车加换行 db 13
字符串_换行 db 10,0
字符串_NONE db 'none ',0
字符串_除法错误 db 13,10,'Division Error',0
字符串_未定义的操作码 db 13,10,'Undefined Opcode Exception',0
字符串_双重错误 db 13,10,'Double Fault',0
字符串_无效的TSS段 db 13,10,'Invalid TSS',0
字符串_段不存在 db 13,10,'Segment Not Present',0
字符串_栈段故障 db 13,10,'Stack-Segment Fault',0
字符串_一般性保护错误 db 13,10,'General Protection Fault',0
字符串_页错误 db 13,10,'Page Fault',0
字符串_OSHAL db 'OPERATINGSYSTEM/HARDWAREABSTRACTIONLAYER/',0
字符串_MEM db 'MEMORYMANAGER.BIN',0
;字符串_栈大小已超出了实模式的寻址能力 db 13,10,'The stack size has exceeded the addressing capability of real mode.',0


全局描述表指针:;Global Descriptor Table
dw 全局描述表结束 - 全局描述表起始 - 1;长度-1以忽略后1字节，因为计算机是从0开始计数的
dd 全局描述表起始 + initialize起始;idt的位置

;https://wiki.osdev.org/Global_Descriptor_Table
;align 8
全局描述表起始:
dw 0000h,0000h,0000h,0000h;空描述符
—64位代码段 dw 0000h,0000h,9b00h,0020h;长模式使用的CS
;—64位数据段 dw 0000h,0000h,9300h,0000h;长模式使用的DS
兼容保护模式32位代码段 dw 0FFFFh,0000h,9b00h,00cFh;兼容保护模式使用的CS

—16位代码段:;dw 0FFFFh,0FFF0h,9F0Fh,0000h;实模式使用的CS
dw 0FFFFh;段界限，段长度
db 0F0h,0FFh,0Fh;注意，基地址，段起始
db 9Fh;10011111b;段属性
db 0;1100_1111b;段属性_段长度，段界限1111b
db 0;段基址，段起始00h

;—16位数据段:;dw 0FFFFh,0000h,9300h,0000h;实模式ds
;dw 0FFFFh;段界限，段长度
;db 00,00,00;注意，基地址，段起始
;db 93h;10010011b;段属性
;db 0;1100_1111b;段属性_段长度，段界限1111b
;db 0;段基址，段起始00h
R3DATA dq 0x0020F30000000000
R3CODE dq 0x0020Fb0000000000
dq 0
TSS指针表起始:
dq 0,0;由2个描述符组成的1个TSS描述符
全局描述表结束:


ContinueAddress dd 0,0


调用状态跳转表起始:
dq 空闲的调用 + initialize起始
dq nnllnnl + initialize起始
调度中心的不常用的调用函数地址 dq 调度中心的不常用的调用 + initialize起始
dq 一般的调用 + initialize起始
dq 挂起的调用 + initialize起始
dq 失效的调用 + initialize起始
dq 创建共享内存块 + initialize起始
调用状态跳转表结束:

调度中心不常用的调用表起始:
dq 修改系统调用表 + initialize起始


实模式代码指针:
实模式代码的位置 dw 0

中断向量表指针:;Interrupt Vector Table
dw 4 * 256 - 1;实模式有256个中断项，每个项的长度为4byte，别忘了-1byte
dd 0;起始于0结束于3FF

—64位中断描述符表指针:
dw 中断描述符表结束 - 中断描述符表起始 - 1
dq 中断描述符表起始 - 跳板起始


—32位代码指针:
dd —32位代码 + initialize起始
dw 兼容保护模式32位代码段 - 全局描述表起始


处理器核心数量 dw 1;默认拥有1个处理器核心因为1个都没有你将无法运行代码

常量结束:



_空值变量起始:
长模式中断表信息的位置:
长模式中断表长度 equ 长模式中断表信息的位置 + 0
长模式中断表位置 equ 长模式中断表长度 + 2
系统调用项数量 equ 长模式中断表位置 + 8
系统调用表末尾指针 equ 系统调用项数量 + 1
;设置系统调用 dd 0;程标识符
;dq 0;程标识符RiP
;系统调用表末尾指针 equ 系统调用表起始+4
进程控制项指针表起始 equ 系统调用表末尾指针
进程标识表结束 equ 进程控制项指针表起始 + 4
线程控制表末尾指针 equ 进程标识表结束
进程控制表结束 equ 线程控制表末尾指针 + 4
共享内存表起始 equ 进程控制表结束 + 4

_空值变量结束 equ 共享内存表起始 + 4



_堆起始 equ _空值变量结束 + 4
;堆布局
;Kernelinitialize.Bin内存页表
;Kernelinitialize.Bin中断描述符表64

;内存布局表
;MemoryManager内存页表
;系统调用表
;进程控制表
;共享内存表





